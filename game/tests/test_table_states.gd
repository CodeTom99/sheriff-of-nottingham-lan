extends SceneTree
## Renders the table against real rule-engine views while walking through phases.

var table
var net
var core


func _initialize() -> void:
	call_deferred("_run")


func _core_start(player_count: int) -> void:
	var names: Array = []
	for index in range(player_count):
		names.append("玩家%d" % (index + 1))
	core = ClassDB.instantiate("NDHGameCore")
	print("start_game=", core.call("start_game", JSON.stringify({"players": names, "seed": 4242, "starting_sheriff": 0})))


func _view_for(viewer: int) -> Dictionary:
	return net._parse_json(core.call("get_view", viewer))


func _show(viewer: int) -> void:
	net.my_index = viewer
	net.local_view = _view_for(viewer)
	table._on_view_updated(net.local_view)
	await process_frame
	await process_frame
	print("shown viewer=", viewer, " phase=", net.local_view.get("phase"), " hand=", net.local_view.get("players", [])[viewer].get("hand_count"))


func _pass_market(player: int) -> void:
	print("market ", core.call("apply_action", player, JSON.stringify({
		"type": "market",
		"set_aside": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"take_pile_0": 0,
		"take_pile_1": 0,
		"discard_pile": 0,
	})))


func _load_one(player: int) -> void:
	var view := _view_for(player)
	var hand: Array = view.get("players", [])[player].get("hand", [])
	var cards := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	for type in range(hand.size()):
		if int(hand[type]) > 0:
			cards[type] = 1
			break
	print("load ", core.call("apply_action", player, JSON.stringify({"type": "load_bag", "cards": cards})))


func _declare(player: int, goods: int) -> void:
	var view := _view_for(player)
	var count := int(view.get("players", [])[player].get("bag_count", 0))
	print("declare ", core.call("apply_action", player, JSON.stringify({"type": "declare", "goods": goods, "count": count})))


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	_core_start(3)
	var scene: PackedScene = load("res://scenes/game_table.tscn")
	table = scene.instantiate()
	root.add_child(table)
	await _show(0)

	_pass_market(1)
	_pass_market(2)
	await _show(1)

	_load_one(1)
	_load_one(2)
	await _show(1)
	await _show(2)

	_declare(1, 0)
	_declare(2, 0)
	await _show(0)

	print("select=", core.call("apply_action", 0, JSON.stringify({"type": "select_target", "target": 1})))
	await _show(0)
	await _show(1)
	print("offer=", core.call("apply_action", 1, JSON.stringify({
		"type": "offer",
		"gold": 2,
		"stand_goods": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"bag_goods": [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
	})))
	await _show(0)
	await _show(1)
	table._open_offer_clicked()
	await process_frame
	await process_frame
	print("offer_modal_open=", table._modal_kind)
	table._close_modal()
	table._offer_dialog_requested = false
	await process_frame

	print("pass=", core.call("apply_action", 0, JSON.stringify({"type": "pass"})))
	print("select2=", core.call("apply_action", 0, JSON.stringify({"type": "select_target", "target": 2})))
	print("pass2=", core.call("apply_action", 0, JSON.stringify({"type": "pass"})))
	await _show(0)
	print("end_round=", core.call("apply_action", 0, JSON.stringify({"type": "end_round"})))
	await _show(0)
	print("DONE")
	quit(0)
