extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await create_timer(3.0).timeout
	print("refresh_hz=", DisplayServer.screen_get_refresh_rate(),
		" fps=", Engine.get_frames_per_second(),
		" max_fps=", Engine.max_fps,
		" vsync_mode=", DisplayServer.window_get_vsync_mode(),
		" window_mode=", DisplayServer.window_get_mode(),
		" window=", DisplayServer.window_get_size(),
		" saved_mode=", root.get_node("DisplayOptions").fps_mode)
	quit(0)
