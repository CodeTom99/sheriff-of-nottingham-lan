extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	for path in ["res://scenes/main_menu.tscn", "res://scenes/lobby.tscn", "res://scenes/game_table.tscn"]:
		var scene: PackedScene = load(path)
		if scene == null:
			print("LOAD_FAILED ", path)
			continue
		var instance := scene.instantiate()
		root.add_child(instance)
		await process_frame
		print("LOADED ", path, " -> ", instance.name)
		instance.queue_free()
		await process_frame
	quit(0)
