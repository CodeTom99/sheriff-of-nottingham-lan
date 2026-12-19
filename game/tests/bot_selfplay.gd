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
##   ... -- --players 4 --difficulty 3 --games 3 --seed-base 500 --verbose
##   ... -- --players 5 --difficulty 0,1,2,3,4,5 --royal
##   ... -- --players 4 --seat-difficulties 0,1,2,3 --games 2
##
## Options (after `--`):
##   --players 3,4,5          seat counts to play                      (default 3,4,5)
##   --difficulty 0,1,2,3,4,5 homogeneous difficulty list per table   (default 0,1,2,3,4,5)
##                              0=简单 easy, 1=普通 normal, 2=困难 hard,
##                              3=大师 master, 4=赌徒 gambler, 5=老好人 good guy
##   --seat-difficulties 0,1,2,3   explicit per-seat difficulty map (overrides --difficulty)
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
##
## Default run = 3 player counts x 6 difficulties x 1 seed = 18 base games.
## Add `--royal --hand-size 7 --remove-random 10` for 18 Royal/7-card/remove-10
## games.  The final `TIER` lines show each difficulty's observable personality:
## average bag size, truth share of inspected bags, real-offer rate, accepted
## bribe rate, average gold per real offer and average winning score.

const Harness = preload("res://tests/bot_play_harness.gd")

const TIER_LABELS := ["easy", "normal", "hard", "master", "gambler", "good_guy"]
const TIER_NAMES_ZH := ["简单", "普通", "困难", "大师", "赌徒", "老好人"]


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
	var difficulty_list := _int_list(_read_arg(args, "--difficulty", "0,1,2,3,4,5"), "--difficulty")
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
	for raw_difficulty_check in difficulty_list:
		if int(raw_difficulty_check) < 0 or int(raw_difficulty_check) > 5:
			print("BOT_SELFPLAY FAIL: difficulty %d is outside 0..5." % int(raw_difficulty_check))
			quit(1)
			return
	for raw_seat_check in seat_difficulties:
		if int(raw_seat_check) < 0 or int(raw_seat_check) > 5:
			print("BOT_SELFPLAY FAIL: seat difficulty %d is outside 0..5." % int(raw_seat_check))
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
	var gold_offered_total := 0
	var tier_stats: Dictionary = {}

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
				gold_offered_total += int(stats.get("gold_offered", 0))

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
				if seat_difficulties.is_empty() and bool(result.get("ok", false)):
					_accumulate_tier(tier_stats, str(mode["label"]), result, stats, top_total)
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
					print("  offers: gold_offered=%d stand_goods_offered=%d bag_goods_promised=%d" % [
						int(stats.get("gold_offered", 0)), int(stats.get("stand_goods_offered", 0)),
						int(stats.get("bag_goods_promised", 0))])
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
	print("BOT_SELFPLAY OFFER_VALUE gold_offered=%d" % gold_offered_total)
	_print_tier_stats(tier_stats)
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


func _accumulate_tier(tiers: Dictionary, tier_key: String, result: Dictionary, stats: Dictionary, top_total: int) -> void:
	var entry: Dictionary = tiers.get(tier_key, {
		"games": 0, "steps": 0, "top_total": 0, "bags": {},
		"truthful": 0, "lies": 0, "bribed": 0, "free": 0,
		"offers": 0, "nonzero": 0, "gold_offered": 0,
		"stand_goods_offered": 0, "bag_goods_promised": 0, "debts_paid": 0,
		"declared_truthful": 0, "declared_lies": 0,
	})
	entry["games"] = int(entry["games"]) + 1
	entry["steps"] = int(entry["steps"]) + int(result.get("steps", 0))
	entry["top_total"] = int(entry["top_total"]) + top_total
	_merge_counts(entry["bags"], stats.get("bags_by_size", {}))
	entry["truthful"] = int(entry["truthful"]) + int(stats.get("truthful_inspections", 0))
	entry["lies"] = int(entry["lies"]) + int(stats.get("lies_found", 0))
	entry["bribed"] = int(entry["bribed"]) + int(stats.get("bribed_passes", 0))
	entry["free"] = int(entry["free"]) + int(stats.get("free_passes", 0))
	entry["offers"] = int(entry["offers"]) + int(stats.get("offers", 0))
	entry["nonzero"] = int(entry["nonzero"]) + int(stats.get("nonzero_offers", 0))
	entry["gold_offered"] = int(entry["gold_offered"]) + int(stats.get("gold_offered", 0))
	entry["stand_goods_offered"] = int(entry["stand_goods_offered"]) + int(stats.get("stand_goods_offered", 0))
	entry["bag_goods_promised"] = int(entry["bag_goods_promised"]) + int(stats.get("bag_goods_promised", 0))
	entry["debts_paid"] = int(entry["debts_paid"]) + int(stats.get("debts_paid", 0))
	entry["declared_truthful"] = int(entry["declared_truthful"]) + int(stats.get("declared_truthful", 0))
	entry["declared_lies"] = int(entry["declared_lies"]) + int(stats.get("declared_lies", 0))
	tiers[tier_key] = entry


func _print_tier_stats(tiers: Dictionary) -> void:
	if tiers.is_empty():
		return
	var tier_keys: Array = tiers.keys()
	tier_keys.sort_custom(func(a, b) -> bool: return int(a) < int(b))
	for raw_key in tier_keys:
		var key := str(raw_key)
		var difficulty := int(key)
		var entry: Dictionary = tiers[raw_key]
		var bags: Dictionary = entry["bags"]
		var bags_total := 0
		var bag_size_sum := 0
		for raw_size in bags.keys():
			bags_total += int(bags[raw_size])
			bag_size_sum += int(raw_size) * int(bags[raw_size])
		var inspected := int(entry["truthful"]) + int(entry["lies"])
		var truth_share_text := "n/a"
		if inspected > 0:
			truth_share_text = "%.2f" % (float(entry["truthful"]) / float(inspected))
		var declarations := int(entry["declared_truthful"]) + int(entry["declared_lies"])
		var honest_rate := float(entry["declared_truthful"]) / float(maxi(1, declarations))
		var offer_rate := float(entry["nonzero"]) / float(maxi(1, bags_total))
		var accepted_rate := float(entry["bribed"]) / float(maxi(1, bags_total))
		var avg_bag := float(bag_size_sum) / float(maxi(1, bags_total))
		var avg_top := float(entry["top_total"]) / float(maxi(1, int(entry["games"])))
		var avg_gold := float(entry["gold_offered"]) / float(maxi(1, int(entry["nonzero"])))
		var avg_gold_per_bag := float(entry["gold_offered"]) / float(maxi(1, bags_total))
		var avg_promised := float(entry["bag_goods_promised"]) / float(maxi(1, int(entry["nonzero"])))
		var label: String = str(TIER_LABELS[difficulty]) if difficulty >= 0 and difficulty < TIER_LABELS.size() else str(difficulty)
		var name_zh: String = str(TIER_NAMES_ZH[difficulty]) if difficulty >= 0 and difficulty < TIER_NAMES_ZH.size() else "?"
		print("BOT_SELFPLAY TIER difficulty=%d(%s/%s) games=%d avg_steps=%.1f bags_total=%d avg_bag=%.2f honest_rate=%.2f inspect_rate=%.2f truth_share=%s offer_rate=%.2f accepted_rate=%.2f avg_gold_per_offer=%.1f avg_gold_per_bag=%.1f avg_promised=%.1f avg_top=%.1f" % [
			difficulty, label, name_zh, int(entry["games"]),
			float(entry["steps"]) / float(maxi(1, int(entry["games"]))),
			bags_total, avg_bag, honest_rate, float(inspected) / float(maxi(1, bags_total)), truth_share_text,
			offer_rate, accepted_rate, avg_gold, avg_gold_per_bag, avg_promised, avg_top])


func _format_counts(counts: Variant) -> String:
	if not (counts is Dictionary):
		return "{}"
	var keys: Array = (counts as Dictionary).keys()
	keys.sort_custom(func(a, b) -> bool: return str(a) < str(b))
	var parts: PackedStringArray = PackedStringArray()
	for key in keys:
		parts.append("%s:%d" % [str(key), int((counts as Dictionary).get(key, 0))])
	return "{" + ", ".join(parts) + "}"
