extends SceneTree
## Windowed v1.2 visual pass: settings overlay, paged tutorial, profile/achievements
## and voice settings. Run WITHOUT --headless:
##   godot --path game --resolution 1600x900 --script res://tests/test_screenshots_v12.gd

const ProfileStore = preload("res://scripts/profile_store.gd")
const ProfileOverlay = preload("res://scripts/profile_overlay.gd")
const TutorialOverlay = preload("res://scripts/tutorial_overlay.gd")

var shot_dir := ""
var net
var table
var temp_profile := "user://_shot_profile.cfg"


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


func _wait_scene(path: String, timeout_ms: int = 6000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _press_button(root_node: Node, node_names: Array, texts: Array) -> bool:
	for node_name in node_names:
		var found := root_node.find_child(str(node_name), true, false)
		if found is BaseButton:
			(found as BaseButton).pressed.emit()
			return true
	for button in root_node.find_children("*", "Button", true, false):
		if button is Button and texts.has(str((button as Button).text)):
			(button as Button).pressed.emit()
			return true
	return false


func _row(player: int, rank: int, total: int, extra: Dictionary = {}) -> Dictionary:
	var bonus := int(extra.get("bonus", 0))
	var gold := int(extra.get("gold", maxi(0, total - bonus)))
	return {
		"player": player, "rank": rank, "gold": gold, "goods_value": maxi(0, total - gold - bonus),
		"bonus": bonus, "total": total, "legal_count": int(extra.get("legal_count", 6)),
		"contraband_count": int(extra.get("contraband_count", 0)),
		"stand": extra.get("stand", [3, 2, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
		"bonuses": extra.get("bonuses", []),
	}


func _seed_game(seat: int, rows: Array, winners: Array, options: Dictionary, log_events: Array, bots: Array, names: Array) -> Dictionary:
	var players: Array = []
	for index in range(rows.size()):
		players.append({"name": str(names[index]) if index < names.size() else "玩家%d" % (index + 1)})
	return {
		"phase": "game_over", "you": seat, "player_count": rows.size(),
		"round": int(options.get("total_rounds", 9)), "total_rounds": int(options.get("total_rounds", 9)),
		"options": options, "bots": bots, "players": players, "log": log_events,
		"game_over": {"scoreboard": rows, "winners": winners},
	}


func _seed_profile() -> void:
	ProfileStore.set_data_path(temp_profile)
	ProfileStore.reset_stats()
	var base_options := {"use_royal_goods": false, "hand_size": 6, "remove_random": 0, "quick_game": false}
	var names := ["亚瑟", "玛丽", "电脑·罗宾", "电脑·图克"]
	var g1 := _seed_game(1, [
		_row(1, 1, 108, {"bonus": 20, "bonuses": [{"role": "king", "type": 0, "amount": 20}]}),
		_row(0, 2, 95, {"bonus": 15}),
		_row(2, 3, 82),
		_row(3, 4, 70),
	], [1], base_options, [
		{"event": "game_start"}, {"event": "round_start", "round": 1, "sheriff": 0},
		{"event": "bag_inspected", "player": 1, "truthful": true, "fine": 0},
		{"event": "bag_inspected", "player": 2, "truthful": false, "fine": 8},
		{"event": "round_start", "round": 2, "sheriff": 1},
		{"event": "bag_inspected", "player": 2, "truthful": false, "fine": 6},
		{"event": "round_start", "round": 3, "sheriff": 2},
		{"event": "game_over", "winners": [1]},
	], [false, false, true, true], names)
	ProfileStore.record_game(g1, 1, "shot-g1")
	var royal_stand := [3, 2, 2, 1, 0, 0, 0, 0, 1, 1, 0, 1, 0, 0, 0]
	var g2_options := {"use_royal_goods": true, "hand_size": 7, "remove_random": 10, "quick_game": true, "total_rounds": 3}
	var g2 := _seed_game(1, [
		_row(1, 1, 132, {"bonus": 20, "stand": royal_stand, "bonuses": [{"role": "king", "type": 0, "amount": 20}]}),
		_row(0, 2, 104, {"stand": [1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]}),
		_row(2, 3, 88, {"stand": [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]}),
		_row(3, 4, 77, {"stand": [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]}),
	], [1], g2_options, [
		{"event": "game_start", "options": g2_options}, {"event": "round_start", "round": 1, "sheriff": 0},
		{"event": "bag_inspected", "player": 1, "truthful": true, "fine": 0},
		{"event": "game_over", "winners": [1]},
	], [false, false, true, true], ["亚瑟", "玛丽", "电脑·罗宾", "电脑·图克"])
	ProfileStore.record_game(g2, 1, "shot-g2")
	var g3 := _seed_game(1, [
		_row(1, 1, 164, {"bonus": 30, "stand": [4, 3, 4, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "bonuses": [{"role": "king", "type": 0, "amount": 20}, {"role": "king", "type": 1, "amount": 10}]}),
		_row(0, 2, 131, {"bonus": 15}),
		_row(2, 3, 102),
		_row(3, 4, 90),
	], [1], base_options, [{"event": "game_over", "winners": [1]}], [false, false, true, true], ["亚瑟", "玛丽", "电脑·罗宾", "电脑·图克"])
	ProfileStore.record_game(g3, 1, "shot-g3")


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	_seed_profile()
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_scene("res://scenes/main_menu.tscn"):
		print("V12_SHOTS_FAILED menu")
		_cleanup_profile()
		quit(1)
		return
	var menu = current_scene
	await create_timer(0.35).timeout

	menu._open_settings()
	await create_timer(0.3).timeout
	await _capture("14_settings_overlay")
	menu._close_settings()
	await create_timer(0.2).timeout

	menu._on_tutorial_pressed()
	await create_timer(0.35).timeout
	var tutorial_layer := menu.find_child("TutorialOverlay", true, false)
	await _capture("15_tutorial_welcome")
	if tutorial_layer != null:
		_press_button(tutorial_layer, ["TutorialNextButton"], ["下一步"])
		await create_timer(0.2).timeout
		_press_button(tutorial_layer, ["TutorialNextButton"], ["下一步"])
		await create_timer(0.25).timeout
	await _capture("16_tutorial_phases")
	if tutorial_layer != null and is_instance_valid(tutorial_layer):
		_press_button(tutorial_layer, ["TutorialCloseButton", "TutorialSkipButton"], ["跳过", "关闭"])
		await create_timer(0.35).timeout

	var profile_layer = ProfileOverlay.show_overlay(menu)
	await create_timer(0.4).timeout
	await _capture("17_profile_achievements")
	if profile_layer != null and is_instance_valid(profile_layer):
		_press_button(profile_layer, ["ProfileCloseButton"], ["关闭"])
		await create_timer(0.3).timeout

	# Voice settings: real GameTable with one other human + two bots in the lobby list.
	var core = ClassDB.instantiate("NDHGameCore")
	var started: Dictionary = net._parse_json(core.call("start_game", JSON.stringify({
		"players": ["亚瑟", "玛丽", "电脑·罗宾", "电脑·图克"], "seed": 2026, "starting_sheriff": 0,
		"quick_game": true,
	})))
	if not bool(started.get("ok", false)):
		print("V12_SHOTS_FAILED core start ", started)
		_cleanup_profile()
		quit(1)
		return
	net.is_host = true
	net.is_client = false
	net.game_active = true
	net.my_index = 0
	net.local_view = net._parse_json(core.call("get_view", 0))
	net.lobby_players = [
		{"peer_id": 1, "name": "亚瑟", "is_bot": false, "ready": true},
		{"peer_id": 2, "name": "玛丽", "is_bot": false, "ready": true},
		{"peer_id": 0, "name": "电脑·罗宾", "is_bot": true, "bot_difficulty": 1, "ready": true},
		{"peer_id": 0, "name": "电脑·图克", "is_bot": true, "bot_difficulty": 2, "ready": true},
	]
	var scene: PackedScene = load("res://scenes/game_table.tscn")
	table = scene.instantiate()
	root.add_child(table)
	await process_frame
	await process_frame
	table._open_voice_settings()
	await create_timer(0.5).timeout
	await _capture("18_voice_settings")
	var voice_layer: Control = table._voice_settings_overlay
	if voice_layer != null and is_instance_valid(voice_layer):
		_press_button(voice_layer, ["CloseVoiceSettingsButton"], ["关闭"])
		await create_timer(0.3).timeout

	_cleanup_profile()
	print("V12_SHOTS_DONE")
	quit(0)


func _cleanup_profile() -> void:
	ProfileStore.set_data_path("")
	var absolute := ProjectSettings.globalize_path(temp_profile)
	if FileAccess.file_exists(temp_profile):
		DirAccess.remove_absolute(absolute)
	ProfileStore.reload_from_disk()
