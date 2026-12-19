extends SceneTree
## Headless end-to-end UI test client:
##   godot --headless --path game --script res://tests/ui_e2e_client.gd -- Name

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
	var args := OS.get_cmdline_user_args()
	var my_name := "UIClient"
	if args.size() > 0:
		my_name = str(args[0])
	var net = root.get_node("Net")
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_for_scene("res://scenes/main_menu.tscn", 5000):
		print("CLIENT_UI_ERROR menu did not load")
		quit(1)
		return
	var menu = current_scene
	menu._name_edit.text = my_name
	menu._address_edit.text = "127.0.0.1"
	menu._port_spin.value = TEST_PORT
	menu._on_join_pressed()
	if not await _wait_for_scene("res://scenes/lobby.tscn", 10000):
		print("CLIENT_UI_ERROR lobby did not load")
		quit(1)
		return
	var lobby = current_scene
	var ready_deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < ready_deadline and net.my_index < 0:
		await create_timer(0.05).timeout
	if net.my_index < 0:
		print("CLIENT_UI_ERROR never got a lobby seat")
		quit(1)
		return
	var ready_clicked := false
	while Time.get_ticks_msec() < ready_deadline:
		await create_timer(0.05).timeout
		if net.is_client and net.my_index >= 0 and net.my_index < net.lobby_players.size() and bool(net.lobby_players[net.my_index].get("ready", false)):
			ready_clicked = true
			break
		if not ready_clicked:
			# Exercise the real lobby "准备" button handler.
			lobby._on_ready_pressed()
	await create_timer(0.1).timeout
	var loaded := await _wait_for_scene("res://scenes/game_table.tscn", 30000)
	if not loaded:
		print("CLIENT_UI_ERROR table did not load")
		quit(1)
		return
	print("CLIENT_UI_TABLE_LOADED name=", my_name)
	var loop_start := Time.get_ticks_msec()
	var game_over_ms := -1
	while Time.get_ticks_msec() - loop_start < 90000:
		await create_timer(0.05).timeout
		if not net.is_client and not net.game_active:
			print("CLIENT_UI_ERROR connection lost")
			quit(1)
			return
		if not net.game_active or net.local_view.is_empty():
			continue
		var view: Dictionary = net.local_view
		if str(view.get("phase", "")) == "game_over":
			if game_over_ms < 0:
				game_over_ms = Time.get_ticks_msec()
				print("CLIENT_UI_GAME_OVER name=", my_name, " rounds=", view.get("round"))
			if Time.get_ticks_msec() - game_over_ms >= 350:
				quit(0)
				return
			continue
		var action: Dictionary = BotLogic.next_action(view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
			await create_timer(0.12).timeout
	print("CLIENT_UI_TIMEOUT name=", my_name, " phase=", net.local_view.get("phase", "<none>"))
	quit(1)
