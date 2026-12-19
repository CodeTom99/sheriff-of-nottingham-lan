extends SceneTree
## Uses a real rule-engine view with an injected debt state to exercise the
## payment dialog's construction and client-side validation.

var net
var table


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	var core = ClassDB.instantiate("NDHGameCore")
	print("start=", core.call("start_game", JSON.stringify({
		"players": ["Debtor", "Creditor", "Third"], "seed": 8, "starting_sheriff": 1,
	})))
	var view: Dictionary = net._parse_json(core.call("get_view", 0))
	view["phase"] = "inspection"
	view["players"][0]["gold"] = 0
	view["players"][0]["stand"] = [1, 0, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	view["players"][0]["contraband"] = [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	view["players"][0]["contraband_count"] = 1
	view["players"][0]["legal"] = [1, 0, 0, 2]
	view["inspection"] = {"target": -1, "unresolved": [2], "offer": null}
	view["pending"] = {
		"active": true,
		"debtor": 0,
		"creditor": 1,
		"remaining": 5,
		"purpose": "inspection_fine",
		"target": 2,
		"legal_total_value": 10,
		"debtor_has_goods": true,
	}
	net.local_view = view
	net.my_index = 0
	net.is_host = false
	net.is_client = false
	net.game_active = false
	var scene: PackedScene = load("res://scenes/game_table.tscn")
	table = scene.instantiate()
	root.add_child(table)
	await process_frame
	await process_frame
	print("phase=", table._phase(), " modal=", table._modal_kind, " spins=", table._pay_spins.keys())
	table._auto_select_pay_goods()
	var goods: Array = table._pay_goods_from_spins()
	print("auto_goods=", goods, " validation='", table._validate_pay_goods(goods), "'")
	print("summary=", table._pay_summary_label.text.replace("\n", " | "))
	var invalid := [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	print("invalid_validation='", table._validate_pay_goods(invalid), "'")
	print("DONE")
	quit(0)
