extends SceneTree
## Exercises the Sheriff's table buttons (select, inspect, accept bribe, pass,
## end round) against a fake local host core.

var net
var core
var table


func _initialize() -> void:
	call_deferred("_run")


func _parse(text: String) -> Dictionary:
	return net._parse_json(text)


func _act(player: int, action: Dictionary) -> Dictionary:
	return _parse(core.call("apply_action", player, JSON.stringify(action)))


func _sync() -> void:
	net._broadcast_views()
	await process_frame
	await process_frame


func _find_button(node: Node, needle: String) -> Button:
	if node is Button and (node as Button).text.find(needle) >= 0:
		return node as Button
	for child in node.get_children():
		var found := _find_button(child, needle)
		if found != null:
			return found
	return null


func _press_button(needle: String) -> bool:
	await process_frame
	var button := _find_button(table._action_box, needle)
	if button == null:
		print("BUTTON_NOT_FOUND ", needle)
		return false
	print("press ", button.text, " disabled=", button.disabled)
	button.pressed.emit()
	await process_frame
	await process_frame
	return true


func _pass_market(player: int) -> void:
	_act(player, {
		"type": "market", "set_aside": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"take_pile_0": 0, "take_pile_1": 0, "discard_pile": 0,
	})
	await _sync()


func _load_one(player: int) -> void:
	var view := _parse(core.call("get_view", player))
	var hand: Array = view["players"][player]["hand"]
	var cards := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	for type in range(hand.size()):
		if int(hand[type]) > 0:
			cards[type] = 1
			break
	_act(player, {"type": "load_bag", "cards": cards})
	await _sync()


func _declare(player: int) -> void:
	var view := _parse(core.call("get_view", player))
	var count := int(view["players"][player]["bag_count"])
	_act(player, {"type": "declare", "goods": 0, "count": count})
	await _sync()


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	core = ClassDB.instantiate("NDHGameCore")
	print("start=", _parse(core.call("start_game", JSON.stringify({
		"players": ["SheriffHost", "B", "C"], "seed": 101, "starting_sheriff": 0,
	}))))
	net.is_host = true
	net.is_client = false
	net.game_active = true
	net._match_core = core
	net.lobby_players = [{"peer_id": 1, "name": "SheriffHost"}]
	net.my_index = 0
	net.local_view = _parse(core.call("get_view", 0))
	var scene: PackedScene = load("res://scenes/game_table.tscn")
	table = scene.instantiate()
	root.add_child(table)
	await process_frame
	await process_frame

	await _pass_market(1)
	await _pass_market(2)
	await _load_one(1)
	await _load_one(2)
	await _declare(1)
	await _declare(2)
	await process_frame
	print("phase=", net.local_view.get("phase"), " sheriff=", net.local_view.get("sheriff"))

	await _press_button("处理 B")
	print("target=", net.local_view.get("inspection", {}).get("target"))
	_act(1, {"type": "offer", "gold": 1, "stand_goods": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "bag_goods": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]})
	await _sync()
	await _press_button("开袋检查")
	print("after inspect unresolved=", net.local_view.get("inspection", {}).get("unresolved"))

	await _press_button("处理 C")
	print("target2=", net.local_view.get("inspection", {}).get("target"))
	_act(2, {"type": "offer", "gold": 2, "stand_goods": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], "bag_goods": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]})
	await _sync()
	await _press_button("接受贿赂并放行")
	print("after accept phase=", net.local_view.get("phase"))
	await _press_button("结束本轮")
	print("next phase=", net.local_view.get("phase"), " round=", net.local_view.get("round"), " sheriff=", net.local_view.get("sheriff"))
	print("DONE")
	quit(0)
