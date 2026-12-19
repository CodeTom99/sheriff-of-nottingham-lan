extends SceneTree
## Exercises the Royal Goods paths in the real table UI: 15-type options,
## 7-card hand header, 15-row offer dialog and Royal contraband in payment.

var net
var table
var core
var failures: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("table_royal: " + message)


func _view(viewer: int) -> Dictionary:
	return net._parse_json(core.call("get_view", viewer))


func _show(view: Dictionary) -> void:
	table._on_view_updated(view)
	await process_frame
	await process_frame


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.is_host = false
	net.is_client = false
	net.game_active = false
	core = ClassDB.instantiate("NDHGameCore")
	var start: Dictionary = net._parse_json(core.call("start_game", JSON.stringify({
		"players": ["A", "B", "C", "D", "E"], "seed": 4242, "starting_sheriff": 0,
		"use_royal_goods": true, "hand_size": 7, "remove_random": 10,
	})))
	_check(bool(start.get("ok", false)), "royal game should start")
	var view0: Dictionary = _view(0)
	net.my_index = 0
	net.local_view = view0
	var scene: PackedScene = load("res://scenes/game_table.tscn")
	table = scene.instantiate()
	root.add_child(table)
	await process_frame
	await process_frame
	_check(view0.get("options", {}).get("use_royal_goods", false) == true, "view options should enable royal goods")
	var real_hand: Array = view0.get("players", [])[0].get("hand", [])
	var real_hand_total := 0
	for amount in real_hand:
		real_hand_total += int(amount)
	_check(real_hand.size() == 15 and real_hand_total == 7, "real 7-card hand should have a 15-slot counts array")

	# Visual fixture: the seeded hand had no Royal cards, so enrich the local hand
	# with all seven Royal types and make the host the current market actor.
	var display_view: Dictionary = view0.duplicate(true)
	display_view["players"][0]["hand"] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1]
	display_view["players"][0]["hand_count"] = 7
	display_view["market"]["current"] = 0
	await _show(display_view)
	_check(table._active_type_count() == 15, "royal table should render 15 card types")
	_check(table._hand_limit() == 7, "hand limit should be 7")
	_check(table._hand_types.size() == 7, "fixture hand should hold 7 cards")
	_check(table._options_label.visible and table._options_label.text.contains("皇家货物"), "top bar should show royal option")
	_check(table._options_label.text.contains("七张手牌") and table._options_label.text.contains("随机移除 10 张"), "top bar should show all optional rules")
	_check(table._hand_header.text.contains("上限 7"), "hand header should mention the 7-card limit")
	_check(table._hand_types.has(8) and table._hand_types.has(14), "Royal goods cards should render in the hand")
	# Reconnect overlay lifecycle is wired through the same Net signal.
	table._on_reconnect_state_changed(true, "连接断开，正在重连…")
	_check(table._reconnect_overlay.visible and table._reconnect_label.text.contains("重连"), "reconnect overlay should show and carry the message")
	table._on_reconnect_state_changed(false, "已重新连接")
	_check(not table._reconnect_overlay.visible, "reconnect overlay should hide after success")

	# Offer modal for a bot target: all 15 goods rows and Royal stand-goods rows.
	var offer_view: Dictionary = _view(1)
	offer_view["phase"] = "inspection"
	offer_view["inspection"] = {"target": 1, "unresolved": [1, 2, 3, 4], "offer": null}
	offer_view["pending"] = null
	offer_view["game_over"] = null
	offer_view["players"][1]["declaration"] = {"goods": 0, "count": 4}
	offer_view["players"][1]["bag"] = [2, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0]
	offer_view["players"][1]["bag_count"] = 4
	offer_view["players"][1]["stand"] = [1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0]
	offer_view["players"][1]["hand_count"] = 7
	await _show(offer_view)
	table._offer_dialog_requested = true
	table._update_modals()
	await process_frame
	_check(table._modal_kind == "offer", "offer dialog should open for the targeted merchant")
	_check(table._offer_bag_spins.size() == 15, "offer dialog should offer all 15 bag-commitment rows")
	_check(table._offer_stand_spins.has(8) and table._offer_stand_spins.has(9), "Royal goods on the stand should be offerable")
	if table._modal_kind == "offer":
		var modal_layer: Control = table._overlay
		var modal_panels: Array = modal_layer.find_children("*", "PanelContainer", true, false)
		_check(not modal_panels.is_empty(), "offer dialog should build a modal panel")
		if not modal_panels.is_empty():
			var panel_height := (modal_panels[0] as Control).size.y
			_check(panel_height <= 900, "offer dialog should fit within the 900px-tall window (actual %d)" % int(panel_height))
	table._close_modal()
	table._offer_dialog_requested = false
	await process_frame

	# Payment dialog with legal goods + Royal contraband.
	var pay_view: Dictionary = _view(0)
	pay_view["phase"] = "inspection"
	pay_view["inspection"] = {"target": -1, "unresolved": [2], "offer": null}
	pay_view["game_over"] = null
	pay_view["players"][0]["gold"] = 0
	pay_view["players"][0]["stand"] = [1, 0, 0, 1, 0, 0, 0, 0, 1, 1, 0, 1, 0, 0, 1]
	pay_view["players"][0]["contraband"] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1, 0, 0, 1]
	pay_view["players"][0]["contraband_count"] = 4
	pay_view["players"][0]["legal"] = [1, 0, 0, 1]
	pay_view["pending"] = {
		"active": true, "debtor": 0, "creditor": 1, "remaining": 14,
		"purpose": "inspection_fine", "target": 2,
		"legal_total_value": 6, "debtor_has_goods": true,
	}
	await _show(pay_view)
	_check(table._modal_kind == "payment", "payment dialog should open for the debtor")
	_check(table._pay_spins.has(8) and table._pay_spins.has(14), "Royal goods should be selectable as contraband payment")
	table._auto_select_pay_goods()
	var goods: Array = table._pay_goods_from_spins()
	_check(goods.size() == 15, "payment counts should be length 15")
	_check(table._validate_pay_goods(goods).is_empty(), "auto-selected legal + Royal payment should be valid")
	_check(int(goods[14]) == 1, "auto payment should use Royal Rooster to cover the shortfall")
	print("TABLE_ROYAL_", "OK" if failures.is_empty() else "FAILED", " failures=", failures.size(),
		" hand=", table._hand_types, " offer_bag_spins=", 15, " pay_spins=", table._pay_spins.keys())
	quit(0 if failures.is_empty() else 1)
