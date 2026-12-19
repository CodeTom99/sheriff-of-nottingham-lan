extends SceneTree
## Windowed visual pass for the new features: five-seat lobby with all options,
## Royal Goods hand, rules quick reference, Royal offer dialog and Royal debt
## payment dialog. Run WITHOUT --headless:
##   godot --path game --resolution 1600x900 --script res://tests/test_screenshots_new.gd

const TEST_PORT := 24634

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


func _wait_scene(path: String, timeout_ms: int = 6000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _show(view: Dictionary) -> void:
	table._on_view_updated(view)
	await process_frame
	await process_frame


func _meta(options: Dictionary) -> Dictionary:
	return {"paused": false, "pause_reason": "", "timeout_seconds": 60, "remaining_ms": 60000, "disconnected": []}


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.ai_step_delay_ms = 1500
	net.bot_sheriff_offer_grace_ms = 8000
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_scene("res://scenes/main_menu.tscn"):
		print("NEW_SHOTS_FAILED menu")
		quit(1)
		return
	var menu = current_scene
	menu._name_edit.text = "亚瑟"
	menu._port_spin.value = TEST_PORT
	menu._password_edit.text = "sheriff"
	menu._on_host_pressed()
	if not await _wait_scene("res://scenes/lobby.tscn"):
		print("NEW_SHOTS_FAILED lobby")
		quit(1)
		return
	var lobby = current_scene
	for _i in range(4):
		lobby._on_add_bot_pressed()
	lobby._royal_check.button_pressed = true
	lobby._hand7_check.button_pressed = true
	lobby._remove10_check.button_pressed = true
	lobby._quick_check.button_pressed = true
	lobby._on_timeout_selected(2)  # 60 seconds
	await create_timer(0.35).timeout
	await _capture("08_lobby_five_options")
	lobby._on_start_pressed()
	if not await _wait_scene("res://scenes/game_table.tscn", 8000):
		print("NEW_SHOTS_FAILED table")
		quit(1)
		return
	table = current_scene
	var deadline := Time.get_ticks_msec() + 6000
	while net.local_view.is_empty() and Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
	await create_timer(0.25).timeout
	await _capture("09_table_royal_options")
	table._on_pause_pressed()
	await create_timer(0.25).timeout

	# Royal hand showcase built on the real initial view (visual-only fixture).
	var royal_view: Dictionary = net.local_view.duplicate(true)
	if royal_view.is_empty():
		print("NEW_SHOTS_FAILED no initial view")
		quit(1)
		return
	var me: Dictionary = royal_view.players[0]
	var hand := [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1]
	me["hand"] = hand
	me["hand_count"] = 7
	royal_view["market"]["current"] = 0
	royal_view["net"] = _meta({})
	await _show(royal_view)
	await _capture("10_table_royal_hand")

	table._open_rules()
	await create_timer(0.3).timeout
	await _capture("11_rules_reference")
	for layer in table.find_children("RulesOverlay", "Control", true, false):
		for button in layer.find_children("*", "Button", true, false):
			if str(button.text) == "知道了":
				button.pressed.emit()
				break
	await create_timer(0.25).timeout

	# Offer dialog with all 15 bag-commitment rows.
	var offer_view: Dictionary = net._parse_json(net._match_core.get_view(1))
	offer_view["phase"] = "inspection"
	offer_view["inspection"] = {"target": 1, "unresolved": [1, 2, 3, 4], "offer": null}
	offer_view["pending"] = null
	offer_view["players"][1]["declaration"] = {"goods": 0, "count": 3}
	offer_view["players"][1]["bag"] = [1, 0, 0, 0, 1, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0]
	offer_view["players"][1]["bag_count"] = 4
	offer_view["players"][1]["stand"] = [1, 0, 1, 0, 1, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0]
	offer_view["players"][1]["hand"] = [0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0]
	offer_view["players"][1]["hand_count"] = 4
	offer_view["net"] = _meta({})
	offer_view["market"] = {"queue": [], "position": 0, "current": -1}
	await _show(offer_view)
	table._offer_dialog_requested = true
	table._update_modals()
	await create_timer(0.35).timeout
	print("NEW_SHOTS_OFFER modal=", table._modal_kind, " stand_spins=", table._offer_stand_spins.size(), " bag_spins=", table._offer_bag_spins.size())
	await _capture("12_offer_dialog_royal")
	table._close_modal()
	table._offer_dialog_requested = false
	await process_frame

	# Debt payment dialog with legal + Royal contraband goods.
	var pay_view: Dictionary = net._parse_json(net._match_core.get_view(0))
	pay_view["phase"] = "inspection"
	pay_view["inspection"] = {"target": -1, "unresolved": [2], "offer": null}
	pay_view["game_over"] = null
	pay_view["players"][0]["gold"] = 0
	pay_view["players"][0]["stand"] = [1, 0, 0, 1, 0, 0, 1, 0, 1, 1, 0, 1, 0, 0, 1]
	pay_view["players"][0]["contraband"] = [0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 0, 1, 0, 0, 1]
	pay_view["players"][0]["contraband_count"] = 4
	pay_view["players"][0]["legal"] = [1, 0, 0, 1]
	pay_view["pending"] = {
		"active": true, "debtor": 0, "creditor": 1, "remaining": 14,
		"purpose": "inspection_fine", "target": 2,
		"legal_total_value": 6, "debtor_has_goods": true,
	}
	pay_view["net"] = _meta({})
	await _show(pay_view)
	table._update_modals()
	await create_timer(0.35).timeout
	print("NEW_SHOTS_PAYMENT modal=", table._modal_kind, " spins=", table._pay_spins.keys())
	await _capture("13_payment_modal_royal")
	table._auto_select_pay_goods()
	print("NEW_SHOTS_PAYMENT auto=", table._pay_goods_from_spins(), " valid='", table._validate_pay_goods(table._pay_goods_from_spins()), "'")
	print("NEW_SHOTS_DONE")
	net.leave_session()
	await create_timer(0.5).timeout
	quit(0)
