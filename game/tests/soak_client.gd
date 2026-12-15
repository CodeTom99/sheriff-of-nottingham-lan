extends SceneTree
## Client companion for the idle soak test.
##   godot --path game --script res://tests/soak_client.gd -- IdleA

const TEST_PORT := 24604


func _initialize() -> void:
	call_deferred("_run")


func _wait_for_scene(path: String, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _stats(name: String, tag: String) -> void:
	var static_mem := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var objects := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var resources := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	print("SOAK_CLIENT %s %s static_mem_mb=%.1f objects=%d resources=%d nodes=%d orphans=%d" % [
		name, tag, static_mem, objects, resources, nodes, orphans])


func _run() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var my_name := "IdleClient"
	if args.size() > 0:
		my_name = str(args[0])
	var net = root.get_node("Net")
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_for_scene("res://scenes/main_menu.tscn", 5000):
		quit(1)
		return
	var menu = current_scene
	menu._name_edit.text = my_name
	menu._address_edit.text = "127.0.0.1"
	menu._port_spin.value = TEST_PORT
	menu._on_join_pressed()
	if not await _wait_for_scene("res://scenes/game_table.tscn", 30000):
		print("SOAK_CLIENT_JOIN_FAILED ", my_name)
		quit(1)
		return
	print("SOAK_CLIENT_TABLE_LOADED ", my_name)
	var display_options = root.get_node("DisplayOptions")
	print("SOAK_CLIENT_DISPLAY ", my_name, " mode=", display_options.fps_mode, " max_fps=", Engine.max_fps,
		" window=", DisplayServer.window_get_size(), " refresh=", DisplayServer.screen_get_refresh_rate())
	_stats(my_name, "start")
	var started := Time.get_ticks_msec()
	var next_print := started + 5000
	while Time.get_ticks_msec() - started < 60000:
		await create_timer(0.2).timeout
		if Time.get_ticks_msec() >= next_print:
			next_print += 5000
			_stats(my_name, "t=%ds phase=%s" % [int((Time.get_ticks_msec() - started) / 1000), str(net.local_view.get("phase", "?"))])
	_stats(my_name, "end")
	quit(0)
