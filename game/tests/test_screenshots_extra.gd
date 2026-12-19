extends SceneTree
## Additional windowed screenshots: 5-player layout, game-over recap, payment dialog.

var shot_dir := ""
var net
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


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	DirAccess.make_dir_recursive_absolute(shot_dir)
	var core = ClassDB.instantiate("NDHGameCore")
	print("start=", core.call("start_game", JSON.stringify({
		"players": ["亚瑟", "玛丽", "罗宾", "约翰", "艾伦"],
		"seed": 3030,
		"starting_sheriff": 0,
	})))
	net.is_host = true
	net.is_client = false
	net.game_active = true
	net._match_core = core
	net.my_index = 1
	net.port = 24567
	net.lobby_players = [
		{"peer_id": 1, "name": "亚瑟"},
		{"peer_id": 2, "name": "玛丽"},
		{"peer_id": 3, "name": "罗宾"},
		{"peer_id": 4, "name": "约翰"},
		{"peer_id": 5, "name": "艾伦"},
	]
	net.local_view = net._parse_json(core.call("get_view", 1))
	change_scene_to_file("res://scenes/game_table.tscn")
	await create_timer(0.4).timeout
	while current_scene == null or current_scene.scene_file_path != "res://scenes/game_table.tscn":
		await create_timer(0.05).timeout
	table = current_scene
	await create_timer(0.3).timeout
	await _capture("05_table_five_players")

	# Fake end-of-game recap built on the real view shape.
	var view: Dictionary = net.local_view.duplicate(true)
	view["phase"] = "game_over"
	view["round"] = view.get("total_rounds", 10)
	view["game_over"] = {
		"scoreboard": [
			{"player": 2, "rank": 1, "gold": 58, "goods_value": 43, "bonus": 20, "total": 121, "legal_count": 12, "contraband_count": 1, "stand": [4, 3, 2, 3, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0], "bonuses": [{"role": "king", "type": 2, "amount": 15}, {"role": "queen", "type": 3, "amount": 5}]},
			{"player": 0, "rank": 2, "gold": 41, "goods_value": 39, "bonus": 30, "total": 110, "legal_count": 13, "contraband_count": 2, "stand": [3, 3, 3, 4, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0], "bonuses": [{"role": "king", "type": 0, "amount": 20}, {"role": "queen", "type": 1, "amount": 10}]},
			{"player": 1, "rank": 3, "gold": 50, "goods_value": 31, "bonus": 15, "total": 96, "legal_count": 10, "contraband_count": 1, "stand": [2, 2, 2, 4, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0], "bonuses": [{"role": "king", "type": 1, "amount": 15}]},
			{"player": 4, "rank": 4, "gold": 47, "goods_value": 26, "bonus": 10, "total": 83, "legal_count": 8, "contraband_count": 0, "stand": [2, 2, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "bonuses": [{"role": "queen", "type": 0, "amount": 10}]},
			{"player": 3, "rank": 5, "gold": 36, "goods_value": 21, "bonus": 0, "total": 57, "legal_count": 7, "contraband_count": 1, "stand": [1, 2, 2, 2, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0], "bonuses": []},
		],
		"winners": [2],
	}
	table._on_view_updated(view)
	await create_timer(0.3).timeout
	await _capture("06_game_over")
	table._close_modal()

	# Fake payment state for the local player.
	var pay_view: Dictionary = net.local_view.duplicate(true)
	pay_view["phase"] = "inspection"
	pay_view["game_over"] = null
	pay_view["players"][1]["gold"] = 0
	pay_view["players"][1]["stand"] = [1, 0, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	pay_view["players"][1]["contraband"] = [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	pay_view["players"][1]["contraband_count"] = 1
	pay_view["players"][1]["legal"] = [1, 0, 0, 2]
	pay_view["pending"] = {
		"active": true, "debtor": 1, "creditor": 0, "remaining": 5,
		"purpose": "inspection_fine", "target": 3,
		"legal_total_value": 10, "debtor_has_goods": true,
	}
	table._on_view_updated(pay_view)
	await create_timer(0.3).timeout
	await _capture("07_payment_modal")
	print("DONE")
	quit(0)
