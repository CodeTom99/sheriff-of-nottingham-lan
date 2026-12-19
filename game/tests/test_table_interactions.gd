extends SceneTree
## Exercises the table's own action handlers against a fake local host core.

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


func _pass_market(player: int) -> void:
	_act(player, {
		"type": "market",
		"set_aside": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"take_pile_0": 0,
		"take_pile_1": 0,
		"discard_pile": 0,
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


func _declare(player: int, goods: int) -> void:
	var view := _parse(core.call("get_view", player))
	var count := int(view["players"][player]["bag_count"])
	_act(player, {"type": "declare", "goods": goods, "count": count})
	await _sync()


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	core = ClassDB.instantiate("NDHGameCore")
	var start_result = zone_start()
	print("start=", start_result)
	net.is_host = true
	net.is_client = false
	net.game_active = true
	net._match_core = core
	net.lobby_players = [{"peer_id": 1, "name": "Host"}]
	net.my_index = 0
	net.local_view = _parse(core.call("get_view", 0))
	var scene: PackedScene = load("res://scenes/game_table.tscn")
	table = scene.instantiate()
	root.add_child(table)
	await process_frame
	await process_frame
	print("opened table phase=", table._phase())

	# Sheriff is player 1, so the market order is 2 then 0.
	await _pass_market(2)
	if table._view["market"]["current"] != 0:
		print("MARKET_NOT_READY current=", table._view["market"]["current"])
		quit(1)
		return
	print("market UI turn ok, hand types=", table._hand_types)
	table._on_hand_card_clicked(0)
	await process_frame
	table._submit_market(false)
	await process_frame
	await process_frame
	print("after market UI action phase=", net.local_view.get("phase"), " hand_count=", _parse(core.call("get_view", 0))["players"][0]["hand_count"])

	# Load phase. Player 2 loads via the core, host uses the UI.
	await _load_one(2)
	if not table._can_select_hand():
		print("LOAD_UI_NOT_SELECTABLE phase=", table._phase())
		quit(1)
		return
	table._on_hand_card_clicked(0)
	await process_frame
	table._submit_load()
	await process_frame
	await process_frame
	print("after load UI action phase=", net.local_view.get("phase"))

	# Declaration order is 2 then 0.
	await _declare(2, 0)
	table._declare_option.selected = 0
	table._submit_declare()
	await process_frame
	await process_frame
	print("after declare UI action phase=", net.local_view.get("phase"))

	# Sheriff selects the host's bag; host opens the offer dialog and submits.
	_act(1, {"type": "select_target", "target": 0})
	await _sync()
	print("inspection target=", net.local_view.get("inspection", {}).get("target"), " can offer=", table._modal_kind)
	table._open_offer_clicked()
	await process_frame
	print("offer modal=", table._modal_kind, " gold_spin=", table._offer_gold_spin != null)
	table._offer_gold_spin.value = 1
	table._submit_offer()
	await process_frame
	await process_frame
	print("offer active=", net.local_view.get("inspection", {}).get("offer", {}).get("active", false))

	# Sheriff accepts, then passes player 2, then ends the round.
	_act(1, {"type": "accept_offer"})
	await _sync()
	_act(1, {"type": "select_target", "target": 2})
	await _sync()
	_act(1, {"type": "pass"})
	await _sync()
	print("phase after bags=", net.local_view.get("phase"))
	_act(1, {"type": "end_round"})
	await _sync()
	print("phase after round=", net.local_view.get("phase"), " round=", net.local_view.get("round"))
	print("DONE")
	quit(0)


func zone_start() -> Dictionary:
	return _parse(core.call("start_game", JSON.stringify({
		"players": ["Host", "B", "C"],
		"seed": 99,
		"starting_sheriff": 1,
	})))
