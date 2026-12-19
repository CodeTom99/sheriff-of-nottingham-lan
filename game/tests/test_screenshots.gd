extends SceneTree
## Windowed screenshot pass. Run WITHOUT --headless:
##   godot --path game --resolution 1600x900 --script res://tests/test_screenshots.gd

var shot_dir := ""
var net
var core
var table


func _initialize() -> void:
	shot_dir = ProjectSettings.globalize_path("res://").path_join("../tools/screenshots").simplify_path()
	call_deferred("_run")


func _capture(name: String) -> void:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	image.save_png(shot_dir + "/" + name + ".png")
	print("CAPTURE ", name, " size=", image.get_size())


func _wait_scene(path: String, timeout_ms: int = 5000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _view(viewer: int) -> Dictionary:
	return net._parse_json(core.call("get_view", viewer))


func _act(player: int, action: Dictionary) -> void:
	var result: Dictionary = net._parse_json(core.call("apply_action", player, JSON.stringify(action)))
	if not result.get("ok", false):
		print("ACTION_ERROR ", action.get("type"), " ", result)


func _setup_core() -> void:
	core = ClassDB.instantiate("NDHGameCore")
	print("start=", core.call("start_game", JSON.stringify({
		"players": ["亚瑟", "玛丽", "罗宾"], "seed": 2026, "starting_sheriff": 0,
	})))


func _pass_market(player: int) -> void:
	_act(player, {
		"type": "market", "set_aside": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"take_pile_0": 0, "take_pile_1": 0, "discard_pile": 0,
	})


func _load_one(player: int) -> void:
	var view := _view(player)
	var hand: Array = view["players"][player]["hand"]
	var cards := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	for type in range(hand.size()):
		if int(hand[type]) > 0:
			cards[type] = 1
			break
	_act(player, {"type": "load_bag", "cards": cards})


func _declare(player: int) -> void:
	var view := _view(player)
	var count := int(view["players"][player]["bag_count"])
	_act(player, {"type": "declare", "goods": 0, "count": count})


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	DirAccess.make_dir_recursive_absolute(shot_dir)
	print("window=", DisplayServer.window_get_size())

	change_scene_to_file("res://scenes/main_menu.tscn")
	await _wait_scene("res://scenes/main_menu.tscn")
	await create_timer(0.3).timeout
	await _capture("01_main_menu")

	net.is_host = true
	net.is_client = false
	net.game_active = false
	net.my_index = 0
	net.port = 24567
	net.lobby_players = [
		{"peer_id": 1, "name": "亚瑟"},
		{"peer_id": 2, "name": "玛丽"},
		{"peer_id": 3, "name": "罗宾"},
	]
	change_scene_to_file("res://scenes/lobby.tscn")
	await _wait_scene("res://scenes/lobby.tscn")
	await create_timer(0.3).timeout
	await _capture("02_lobby")

	_setup_core()
	net.game_active = true
	net.my_index = 1
	net.local_view = _view(1)
	change_scene_to_file("res://scenes/game_table.tscn")
	await _wait_scene("res://scenes/game_table.tscn")
	table = current_scene
	await create_timer(0.4).timeout
	await _capture("03_table_market")

	# Advance to an inspection where player 1 is the target and has a live offer.
	_pass_market(1)
	_pass_market(2)
	_load_one(1)
	_load_one(2)
	_declare(1)
	_declare(2)
	_act(0, {"type": "select_target", "target": 1})
	var view1 := _view(1)
	var declared: Dictionary = view1["players"][1]["declaration"]
	var count := int(declared["count"])
	var goods := int(declared["goods"])
	var bag_offer := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	bag_offer[goods] = 1
	_act(1, {
		"type": "offer",
		"gold": 2,
		"stand_goods": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"bag_goods": bag_offer,
	})
	table._on_view_updated(_view(1))
	await process_frame
	table._open_offer_clicked()
	await create_timer(0.3).timeout
	await _capture("04_table_offer_dialog")
	print("DONE")
	quit(0)
