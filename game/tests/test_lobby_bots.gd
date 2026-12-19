extends SceneTree
## UI-level solo setup: host adds two bots, enables all optional rules and a
## 30-second action timer through the real lobby controls, starts the match,
## then exercises host pause/resume through the real table scene.

const TEST_PORT := 24631
const BotLogic = preload("res://tests/net_bot_logic.gd")

var failures: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("lobby_bots: " + message)


func _wait_for_scene(path: String, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _run() -> void:
	await process_frame
	var net = root.get_node("Net")
	net.ai_step_delay_ms = 35
	net.bot_sheriff_offer_grace_ms = 200
	net.reconnect_retry_ms = 150
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_for_scene("res://scenes/main_menu.tscn", 5000):
		print("LOBBY_BOTS_FAILED menu")
		quit(1)
		return
	var menu = current_scene
	menu._name_edit.text = "SoloUI"
	menu._port_spin.value = TEST_PORT
	menu._password_edit.text = "solo-secret"
	menu._on_host_pressed()
	if not await _wait_for_scene("res://scenes/lobby.tscn", 5000):
		print("LOBBY_BOTS_FAILED lobby")
		quit(1)
		return
	var lobby = current_scene
	_check(net.has_room_password(), "host password should be recorded")
	_check(lobby._settings_hint_label.text.contains("房门密码：已设置"), "lobby hint should show that a room password is set")
	_check(not lobby._add_bot_button.disabled, "add-bot button should be enabled")
	lobby._bot_difficulty_option.select(2)
	lobby._on_add_bot_pressed()
	lobby._bot_difficulty_option.select(1)
	lobby._on_add_bot_pressed()
	_check(net.lobby_players.size() == 3, "host + 2 bots expected")
	_check(lobby._player_list.get_child_count() == 3, "lobby should render 3 rows")
	_check(int(net.lobby_players[1].get("bot_difficulty", -1)) == 2, "first bot should be hard")
	_check(bool(net.lobby_players[2].get("is_bot", false)), "second seat should be a bot")
	_check(not lobby._start_button.disabled, "start should be enabled with 3 seats")
	lobby._royal_check.button_pressed = true
	lobby._hand7_check.button_pressed = true
	lobby._remove10_check.button_pressed = true
	lobby._quick_check.button_pressed = true
	lobby._on_timeout_selected(1)  # 30 seconds
	_check(bool(net.game_options.get("use_royal_goods", false)), "royal option should apply")
	_check(int(net.game_options.get("hand_size", 0)) == 7, "hand_size should be 7")
	_check(int(net.game_options.get("remove_random", -1)) == 10, "remove_random should be 10")
	_check(bool(net.game_options.get("quick_game", false)), "quick_game should apply")
	_check(int(net.game_options.get("turn_timeout", -1)) == 30, "turn_timeout should be 30")
	_check(lobby._royal_check.button_pressed and lobby._hand7_check.button_pressed, "checkbox states should remain checked")
	_check(lobby._settings_hint_label.text.contains("皇家货物") and lobby._settings_hint_label.text.contains("行动限时 30 秒"), "settings summary should reflect choices")
	_check(lobby._settings_hint_label.text.contains("快速局"), "settings summary should mention quick game")
	lobby._on_start_pressed()
	if not await _wait_for_scene("res://scenes/game_table.tscn", 8000):
		print("LOBBY_BOTS_FAILED table")
		quit(1)
		return
	var table = current_scene
	var deadline := Time.get_ticks_msec() + 5000
	while net.local_view.is_empty() and Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
	var view: Dictionary = net.local_view
	_check(not view.is_empty(), "table should receive a view")
	if not view.is_empty():
		_check(view.get("options", {}).get("use_royal_goods", false) == true, "view should expose royal option")
		_check(int(view.get("options", {}).get("hand_size", 0)) == 7, "view should expose 7-card hand")
		_check(bool(view.get("options", {}).get("quick_game", false)), "view should expose quick_game")
		_check(int(view.get("total_rounds", 0)) == 3, "quick 3-player game should last 3 rounds")
		_check(int(view.get("deck_count", 0)) == 121, "deck should be 121 after deal/removal")
		_check(view.get("bots") == [false, true, true], "bot flags should be passed to table")
		_check(table._options_label.visible and table._options_label.text.contains("皇家货物"), "top bar should list optional rules")
		_check(table._hand_types.size() == 7, "host hand should contain 7 cards")
		_check(table._pause_button.visible and not table._pause_button.disabled, "host pause button should be available")
		_check(table._timer_timeout_seconds == 30, "table should know the 30s timer")
	await create_timer(0.15).timeout
	# Pause through the host button: no AI action or timer should progress.
	table._on_pause_pressed()
	await create_timer(0.15).timeout
	_check(net.is_game_paused(), "game should be paused after host click")
	_check(bool(net.local_view.get("net", {}).get("paused", false)), "view metadata should mark pause")
	_check(table._pause_button.text == "继续游戏", "pause button should switch to continue")
	var paused_snapshot := JSON.stringify(net.local_view.get("log", [])) + "|" + str(net.local_view.get("round", 0)) + "|" + str(net.local_view.get("phase", ""))
	await create_timer(0.9).timeout
	var still_snapshot := JSON.stringify(net.local_view.get("log", [])) + "|" + str(net.local_view.get("round", 0)) + "|" + str(net.local_view.get("phase", ""))
	_check(paused_snapshot == still_snapshot, "state must not advance while paused")
	_check(table._action_box.get_child_count() > 0, "paused action panel should show a pause notice")
	table._on_pause_pressed()
	await create_timer(0.25).timeout
	_check(not net.is_game_paused(), "game should resume after second click")
	_check(table._pause_button.text == "暂停游戏", "pause button should reset its label")
	var resumed_snapshot := still_snapshot
	var resume_deadline := Time.get_ticks_msec() + 2500
	while Time.get_ticks_msec() < resume_deadline and resumed_snapshot == still_snapshot:
		await create_timer(0.03).timeout
		var host_action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not host_action.is_empty():
			net.submit_action(host_action)
		resumed_snapshot = JSON.stringify(net.local_view.get("log", [])) + "|" + str(net.local_view.get("round", 0)) + "|" + str(net.local_view.get("phase", ""))
	_check(resumed_snapshot != still_snapshot, "AI/host action should continue after resume")
	print("LOBBY_BOTS_", "OK" if failures.is_empty() else "FAILED", " failures=", failures.size(), " round=", net.local_view.get("round", 0), " phase=", net.local_view.get("phase", ""))
	net.leave_session()
	await create_timer(0.4).timeout
	quit(0 if failures.is_empty() else 1)
