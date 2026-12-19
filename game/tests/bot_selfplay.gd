extends SceneTree
## BotBrain self-play CLI test.
##
## Every seat is driven by its own BotBrain instance through the real
## NDHGameCore JSON API; each decision receives only that seat's filtered view.
## Prints one line per game plus a summary; exits 1 on the first illegal action,
## stuck state or missing game_over.
##
## Usage (Godot 4.8):
##   & '.\tools\godot\Godot_v4.8-stable_win64.exe' --headless --path '.\game' `
##       --script 'res://tests/bot_selfplay.gd'
##   ... -- --players 4 --difficulty 2 --games 3 --seed-base 500 --verbose
##   ... -- --players 5 --difficulty 0,1,2 --royal
##   ... -- --players 4 --seat-difficulties 0,1,2,1 --games 2
##
## Options (after `--`):
##   --players 3,4,5          seat counts to play                      (default 3,4,5)
##   --difficulty 0,1,2       homogeneous difficulty list per table   (default 0,1,2)
##   --seat-difficulties 0,1,2,1   explicit per-seat difficulty map (overrides --difficulty)
##   --games N                seeds per (players, difficulty) combo   (default 1)
##   --seed-base N            first config seed; seed = base + game   (default 2026)
##   --royal                  enable use_royal_goods (requires 15-type core)
##   --hand-size N            config hand_size (default 6, only sent when != 6)
##   --remove-random N        config remove_random (default 0, only sent when != 0)
##   --verbose                print action / phase counters per game
##   --max-steps N            safety guard per game (default 6000)
##
## Exit code 0 = PASS, 1 = failure (bad args, missing extension, illegal action,
## stuck state, unreachable game_over, ...).

const Harness = preload("res://tests/bot_play_harness.gd")


func _initialize() -> void:
	call_deferred("_run")


func _int_list(text: String, label: String) -> Array:
	var out: Array = []
	for part in text.split(",", false):
		var cleaned := part.strip_edges()
		if cleaned.is_empty():
			continue
		if not cleaned.is_valid_int():
			push_error("%s expects comma-separated integers, got: %s" % [label, text])
			return []
		out.append(int(cleaned))
	return out


func _read_arg(args: Array, name: String, fallback: String) -> String:
	for index in range(args.size() - 1):
		if str(args[index]) == name:
			return str(args[index + 1])
	return fallback


func _run() -> void:
	var args: Array = OS.get_cmdline_user_args()
	if args.has("--help") or args.has("-h"):
		print("bot_selfplay: see the header of res://tests/bot_selfplay.gd for options.")
		quit(0)
		return
	if not ClassDB.class_exists("NDHGameCore"):
		print("BOT_SELFPLAY FAIL: NDHGameCore is not registered (native extension missing?)")
		quit(1)
		return

	var players_list := _int_list(_read_arg(args, "--players", "3,4,5"), "--players")
	var difficulty_list := _int_list(_read_arg(args, "--difficulty", "0,1,2"), "--difficulty")
	var seat_arg := _read_arg(args, "--seat-difficulties", "")
	var seat_difficulties: Array = _int_list(seat_arg, "--seat-difficulties") if not seat_arg.is_empty() else []
	var games := int(_read_arg(args, "--games", "1"))
	var seed_base := int(_read_arg(args, "--seed-base", "2026"))
	var royal := args.has("--royal")
	var hand_size := int(_read_arg(args, "--hand-size", "6"))
	var remove_random := int(_read_arg(args, "--remove-random", "0"))
	var verbose := args.has("--verbose")
	var max_steps := int(_read_arg(args, "--max-steps", str(Harness.MAX_STEPS_PER_GAME)))
	if players_list.is_empty() or games < 1 or max_steps < 10:
		print("BOT_SELFPLAY FAIL: invalid arguments (players/games/max-steps).")
		quit(1)
		return
	if seat_difficulties.is_empty() and difficulty_list.is_empty():
		print("BOT_SELFPLAY FAIL: --difficulty cannot be empty.")
		quit(1)
		return

	var core = ClassDB.instantiate("NDHGameCore")
	var catalog := Harness.parse_catalog(core)
	var types := Harness.catalog_types(catalog)
	if types.is_empty():
		print("BOT_SELFPLAY FAIL: catalog has no types")
		quit(1)
		return
	var catalog_is_royal := types.size() > 8
	if royal and not catalog_is_royal:
		print("BOT_SELFPLAY FAIL: --royal requested but the core catalog only has %d types" % types.size())
		quit(1)
		return

	var config_extra := {}
	if royal:
		config_extra["use_royal_goods"] = true
	if hand_size != 6:
		config_extra["hand_size"] = hand_size
	if remove_random != 0:
		config_extra["remove_random"] = remove_random

	print("BOT_SELFPLAY catalog_types=%d royal_capable=%s use_royal_goods=%s hand_size=%d remove_random=%d" % [
		types.size(), str(catalog_is_royal), str(royal), hand_size, remove_random])

	var started_ms := Time.get_ticks_msec()
	var total_games := 0
	var passed_games := 0
	var failed_games := 0
	var total_steps := 0
	var total_rounds := 0
	var all_actions: Dictionary = {}
	var all_phases: Dictionary = {}
	var all_bags: Dictionary = {}
	var inspect_truthful := 0
	var inspect_lies := 0
	var bribed_passes := 0
	var free_passes := 0
	var offers := 0
	var nonzero_offers := 0
	var fine_total := 0
	var comp_total := 0
	var debts_paid := 0

	for raw_player_count in players_list:
		var player_count := int(raw_player_count)
		var modes: Array = []
		if not seat_difficulties.is_empty():
			if seat_difficulties.size() != player_count:
				print("BOT_SELFPLAY FAIL: --seat-difficulties has %d entries but --players includes %d" % [seat_difficulties.size(), player_count])
				quit(1)
				return
			modes.append({"label": "seat-map", "seats": seat_difficulties.duplicate()})
		else:
			for raw_difficulty in difficulty_list:
				var d := int(raw_difficulty)
				var seats: Array = []
				for _i in range(player_count):
					seats.append(d)
				modes.append({"label": str(d), "seats": seats})
		for raw_mode in modes:
			var mode: Dictionary = raw_mode
			for game_index in range(games):
				var seed_value := seed_base + game_index
				var starting_sheriff := seed_value % player_count
				var brain_seeds: Array = []
				for seat in range(player_count):
					brain_seeds.append(seed_value * 101 + seat * 7919 + 17)
				total_games += 1
				var game_started_ms := Time.get_ticks_msec()
				var seats: Array = mode.get("seats", [])
				var result: Dictionary = Harness.play_game(
					core, types, player_count, seats, brain_seeds, config_extra,
					{
						"seed": seed_value,
						"starting_sheriff": starting_sheriff,
						"max_steps": max_steps,
						"record_trace": false,
					})
				var elapsed := Time.get_ticks_msec() - game_started_ms
				var stats: Dictionary = result.get("stats", {})
				if bool(result.get("ok", false)):
					passed_games += 1
				else:
					failed_games += 1
				total_steps += int(result.get("steps", 0))
				total_rounds += int(result.get("rounds_played", 0))
				_merge_counts(all_actions, stats.get("actions", {}))
				_merge_counts(all_phases, stats.get("phases", {}))
				_merge_counts(all_bags, stats.get("bags_by_size", {}))
				inspect_truthful += int(stats.get("truthful_inspections", 0))
				inspect_lies += int(stats.get("lies_found", 0))
				bribed_passes += int(stats.get("bribed_passes", 0))
				free_passes += int(stats.get("free_passes", 0))
				offers += int(stats.get("offers", 0))
				nonzero_offers += int(stats.get("nonzero_offers", 0))
				fine_total += int(stats.get("fines", 0))
				comp_total += int(stats.get("compensation", 0))
				debts_paid += int(stats.get("debts_paid", 0))

				var outcome := "OK" if bool(result.get("ok", false)) else "FAIL"
				var winner_text := "-"
				var top_total := 0
				if bool(result.get("ok", false)):
					var winners: Array = result.get("winners", [])
					var names: Array = []
					for raw_winner in winners:
						names.append("AI-%d" % (int(raw_winner) + 1))
					winner_text = ",".join(names)
					for row in result.get("scoreboard", []):
						if row is Dictionary and int((row as Dictionary).get("rank", 0)) == 1:
							top_total = int((row as Dictionary).get("total", 0))
							break
				print("GAME %02d %s players=%d difficulty=%s seed=%d sheriff=%d steps=%d rounds=%d/%d winners=%s top_total=%d bags=%s inspect(T/L)=%d/%d bribes=%d offers=%d/%d elapsed=%dms" % [
					total_games, outcome, player_count, str(mode["label"]), seed_value, starting_sheriff,
					int(result.get("steps", 0)), int(result.get("rounds_played", 0)), int(result.get("total_rounds", 0)),
					winner_text, top_total, _format_counts(stats.get("bags_by_size", {})),
					int(stats.get("truthful_inspections", 0)), int(stats.get("lies_found", 0)),
					int(stats.get("bribed_passes", 0)), int(stats.get("nonzero_offers", 0)), int(stats.get("offers", 0)), elapsed])
				if verbose and bool(result.get("ok", false)):
					print("  actions=%s" % _format_counts(stats.get("actions", {})))
					print("  phases=%s" % _format_counts(stats.get("phases", {})))
					print("  inspection: truthful=%d lies=%d fines=%d compensation=%d; passes: bribed=%d free=%d; debts_paid=%d" % [
						int(stats.get("truthful_inspections", 0)), int(stats.get("lies_found", 0)),
						int(stats.get("fines", 0)), int(stats.get("compensation", 0)),
						int(stats.get("bribed_passes", 0)), int(stats.get("free_passes", 0)),
						int(stats.get("debts_paid", 0))])
				if not bool(result.get("ok", false)):
					print("  ERROR: %s" % str(result.get("error", "unknown")))

	var total_elapsed := Time.get_ticks_msec() - started_ms
	print("BOT_SELFPLAY SUMMARY games=%d passed=%d failed=%d steps=%d rounds=%d elapsed_ms=%d" % [
		total_games, passed_games, failed_games, total_steps, total_rounds, total_elapsed])
	print("BOT_SELFPLAY ACTIONS %s" % _format_counts(all_actions))
	print("BOT_SELFPLAY PHASES %s" % _format_counts(all_phases))
	print("BOT_SELFPLAY BAGS %s" % _format_counts(all_bags))
	print("BOT_SELFPLAY OUTCOMES truthful_inspections=%d lies_found=%d bribed_passes=%d free_passes=%d offers=%d nonzero_offers=%d fines=%d compensation=%d debts_paid=%d" % [
		inspect_truthful, inspect_lies, bribed_passes, free_passes, offers, nonzero_offers, fine_total, comp_total, debts_paid])
	if failed_games == 0 and passed_games == total_games:
		print("BOT_SELFPLAY RESULT PASS")
		quit(0)
	else:
		print("BOT_SELFPLAY RESULT FAIL")
		quit(1)


func _merge_counts(target: Dictionary, source: Variant) -> void:
	if not (source is Dictionary):
		return
	for raw_key in (source as Dictionary).keys():
		target[raw_key] = int(target.get(raw_key, 0)) + int((source as Dictionary).get(raw_key, 0))


func _format_counts(counts: Variant) -> String:
	if not (counts is Dictionary):
		return "{}"
	var keys: Array = (counts as Dictionary).keys()
	keys.sort_custom(func(a, b) -> bool: return str(a) < str(b))
	var parts: PackedStringArray = PackedStringArray()
	for key in keys:
		parts.append("%s:%d" % [str(key), int((counts as Dictionary).get(key, 0))])
	return "{" + ", ".join(parts) + "}"
