extends SceneTree


func _initialize() -> void:
	print("NDHGameCore registered: ", ClassDB.class_exists("NDHGameCore"))
	if ClassDB.class_exists("NDHGameCore"):
		var core: RefCounted = ClassDB.instantiate("NDHGameCore")
		print("catalog: ", core.call("get_catalog").substr(0, 120))
		print("is_started before: ", core.call("is_started"))
		var result: String = core.call("start_game", JSON.stringify({"players": ["A", "B", "C"], "seed": 42, "starting_sheriff": 0}))
		print("start_game: ", result)
		print("is_started after: ", core.call("is_started"))
		var view: Variant = JSON.parse_string(core.call("get_view", 0))
		if view is Dictionary:
			print("phase: ", view.get("phase"), " round: ", view.get("round"), "/", view.get("total_rounds"), " sheriff: ", view.get("sheriff"))
			print("players: ", view.get("players").size(), " deck: ", view.get("deck_count"))
	quit()
