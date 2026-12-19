extends SceneTree
## Headless end-to-end UI test host:
##   godot --headless --path game --script res://tests/ui_e2e_host.gd
## Creates a room through the main menu, waits for two clients, starts through
## the lobby button handler, then lets the local bot play its own seat while
## rendering the real table scene.

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24602


func _initialize() -> void:
	call_deferred("_run")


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
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_for_scene("res://scenes/main_menu.tscn", 5000):
		print("HOST_UI_ERROR menu did not load")
		quit(1)
		return
	var menu = current_scene
	menu._name_edit.text = "HostUI"
	menu._port_spin.value = TEST_PORT
	menu._on_host_pressed()
	if not await _wait_for_scene("res://scenes/lobby.tscn", 5000):
		print("HOST_UI_ERROR lobby did not load")
		quit(1)
		return
	print("HOST_UI_LOBBY player_count=", net.lobby_players.size())
	var lobby = current_scene
	var start_deadline := Time.get_ticks_msec() + 25000
	var clicked := false
	while Time.get_ticks_msec() < start_deadline:
		await create_timer(0.05).timeout
		if not clicked and net.lobby_players.size() >= 3 and net.all_humans_ready():
			lobby._on_start_pressed()
			clicked = true
		if clicked and net.game_active:
			break
	if not clicked:
		print("HOST_UI_ERROR clients did not join")
		quit(1)
		return
	if not await _wait_for_scene("res://scenes/game_table.tscn", 10000):
		print("HOST_UI_ERROR table did not load")
		quit(1)
		return
	print("HOST_UI_TABLE_LOADED")
	var loop_start := Time.get_ticks_msec()
	var game_over_ms := -1
	while Time.get_ticks_msec() - loop_start < 90000:
		await create_timer(0.05).timeout
		if not net.game_active or net.local_view.is_empty():
			continue
		var view: Dictionary = net.local_view
		if str(view.get("phase", "")) == "game_over":
			if game_over_ms < 0:
				game_over_ms = Time.get_ticks_msec()
				print("HOST_UI_GAME_OVER rounds=", view.get("round"))
			if Time.get_ticks_msec() - game_over_ms >= 1500:
				quit(0)
				return
			continue
		var action: Dictionary = BotLogic.next_action(view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
			await create_timer(0.12).timeout
	print("HOST_UI_TIMEOUT phase=", net.local_view.get("phase", "<none>"))
	quit(1)
