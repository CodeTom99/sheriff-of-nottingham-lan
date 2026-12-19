extends SceneTree
## End-to-end host-only solo game: host + 2 bots, Royal Goods + 7-card hand
## + random 10-card removal. The host seat is driven by BotBrain through
## Net.submit_action, while the two bot seats are driven by Net itself.

const BotBrain = preload("res://scripts/bot_brain.gd")
const TEST_PORT := 24630

var net
var host_brain
var action_errors: Array = []
var steps := 0


func _initialize() -> void:
	call_deferred("_run")


func _on_action_error(message: String) -> void:
	action_errors.append(message)
	push_error("action_error: " + message)


func _wait_for(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.025).timeout
		if predicate.call():
			return true
	return false


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.action_error.connect(_on_action_error)
	net.ai_step_delay_ms = 40
	net.bot_sheriff_offer_grace_ms = 350
	net.reconnect_retry_ms = 200
	var err: String = net.host_game("SoloHost", TEST_PORT)
	if not err.is_empty():
		print("SOLO_GAME_FAILED host_game: ", err)
		quit(1)
		return
	for difficulty in [1, 2]:
		err = net.add_bot(difficulty)
		if not err.is_empty():
			print("SOLO_GAME_FAILED add_bot: ", err)
			quit(1)
			return
	for pair in [
		["use_royal_goods", true], ["hand_size", 7], ["remove_random", 10],
	]:
		err = net.set_game_option(str(pair[0]), pair[1])
		if not err.is_empty():
			print("SOLO_GAME_FAILED option ", pair[0], ": ", err)
			quit(1)
			return
	err = net.start_game()
	if not err.is_empty():
		print("SOLO_GAME_FAILED start_game: ", err)
		quit(1)
		return
	if not await _wait_for(func() -> bool: return not net.local_view.is_empty(), 5000):
		print("SOLO_GAME_FAILED no initial view")
		quit(1)
		return
	var initial: Dictionary = net.local_view.duplicate(true)
	var cat = net._parse_json(net._match_core.get_catalog())
	host_brain = BotBrain.new(cat.get("types", []), 1, 24630)
	print("SOLO_GAME_START options=", initial.get("options"), " bots=", initial.get("bots"),
		" deck=", initial.get("deck_count"), " hand_limit=", initial.get("options", {}).get("hand_size"))
	var started := Time.get_ticks_msec()
	var deadline := started + 90000
	var last_actions := 0
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if net.local_view.is_empty():
			continue
		if str(net.local_view.get("phase", "")) == "game_over":
			break
		var action: Dictionary = host_brain.decide(net.local_view, 0)
		if not action.is_empty():
			net.submit_action(action)
			steps += 1
		if net.local_view.get("log") is Array:
			last_actions = (net.local_view.log as Array).size()
	if str(net.local_view.get("phase", "")) != "game_over":
		print("SOLO_GAME_FAILED timeout phase=", net.local_view.get("phase"), " round=", net.local_view.get("round"), " steps=", steps, " log=", last_actions)
		net.leave_session()
		quit(1)
		return
	var final_view: Dictionary = net.local_view
	var game_over = final_view.get("game_over")
	var score_rows := 0
	if game_over is Dictionary and game_over.get("scoreboard") is Array:
		score_rows = game_over.scoreboard.size()
	var ok := score_rows == 3 and int(final_view.get("total_rounds", 0)) == 9 and action_errors.is_empty()
	ok = ok and bool(final_view.get("options", {}).get("use_royal_goods", false))
	ok = ok and int(final_view.get("options", {}).get("hand_size", 0)) == 7
	ok = ok and int(final_view.get("options", {}).get("remove_random", -1)) == 10
	ok = ok and final_view.get("bots") is Array and final_view.bots == [false, true, true]
	print("SOLO_GAME_", "OK" if ok else "FAILED", " steps=", steps, " elapsed_s=", int((Time.get_ticks_msec() - started) / 1000.0),
		" round=", final_view.get("round"), " scoreboard_rows=", score_rows, " errors=", action_errors.size())
	net.leave_session()
	await create_timer(0.4).timeout
	quit(0 if ok else 1)
