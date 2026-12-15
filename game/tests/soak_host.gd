extends SceneTree
## Windowed/headless soak test host. Enters a 3-player game through the real UI
## and then idles at the table while printing engine memory/object monitors.
##   godot --path game --script res://tests/soak_host.gd [-- --idle-seconds=60]

const TEST_PORT := 24604
const IDLE_SECONDS := 60


func _initialize() -> void:
	call_deferred("_run")


func _wait_for_scene(path: String, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _stats(tag: String) -> void:
	var static_mem := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var static_max := Performance.get_monitor(Performance.MEMORY_STATIC_MAX) / 1048576.0
	var objects := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var resources := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	print("SOAK_HOST %s static_mem_mb=%.1f static_max_mb=%.1f objects=%d resources=%d nodes=%d orphans=%d" % [
		tag, static_mem, static_max, objects, resources, nodes, orphans])


func _run() -> void:
	await process_frame
	var net = root.get_node("Net")
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_for_scene("res://scenes/main_menu.tscn", 5000):
		quit(1)
		return
	var menu = current_scene
	menu._name_edit.text = "SoakHost"
	menu._port_spin.value = TEST_PORT
	menu._on_host_pressed()
	if not await _wait_for_scene("res://scenes/lobby.tscn", 5000):
		quit(1)
		return
	var lobby = current_scene
	var deadline := Time.get_ticks_msec() + 25000
	var clicked := false
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if not clicked and net.lobby_players.size() >= 3:
			lobby._on_start_pressed()
			clicked = true
		if clicked and net.game_active:
			break
	if not await _wait_for_scene("res://scenes/game_table.tscn", 10000):
		quit(1)
		return
	print("SOAK_HOST_TABLE_LOADED")
	var display_options = root.get_node("DisplayOptions")
	print("SOAK_HOST_DISPLAY mode=", display_options.fps_mode, " max_fps=", Engine.max_fps,
		" window=", DisplayServer.window_get_size(), " refresh=", DisplayServer.screen_get_refresh_rate())
	_stats("start")
	var started := Time.get_ticks_msec()
	var next_print := started + 5000
	while Time.get_ticks_msec() - started < IDLE_SECONDS * 1000:
		await create_timer(0.2).timeout
		if Time.get_ticks_msec() >= next_print:
			next_print += 5000
			_stats("t=%ds phase=%s" % [int((Time.get_ticks_msec() - started) / 1000), str(net.local_view.get("phase", "?"))])
	_stats("end")
	quit(0)
