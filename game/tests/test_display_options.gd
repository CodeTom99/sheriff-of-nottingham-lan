extends SceneTree
## Windowed check for the display settings: FPS modes, fullscreen/F11, and the
## main-menu controls.  Run from the repository root:
##   Godot_v4.8-stable_win64.exe --path game --script res://tests/test_display_options.gd


func _initialize() -> void:
	call_deferred("_run")


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _report(tag: String) -> void:
	var opt = root.get_node("DisplayOptions")
	print("DISPLAY_TEST %s mode=%s max_fps=%d fps=%.1f refresh=%.1f window_mode=%d size=%s fullscreen_flag=%s" % [
		tag, opt.fps_mode, Engine.max_fps, Engine.get_frames_per_second(),
		DisplayServer.screen_get_refresh_rate(), DisplayServer.window_get_mode(),
		str(DisplayServer.window_get_size()), str(opt.fullscreen)])


func _run() -> void:
	await process_frame
	var opt = root.get_node("DisplayOptions")
	if opt.fps_mode != DisplayOptions.FPS_FOLLOW or opt.fullscreen:
		print("DISPLAY_TEST_ERROR unexpected saved defaults: ", opt.fps_mode, " ", opt.fullscreen)
		quit(1)
		return
	await _wait(1.5)
	_report("default_follow")
	opt.set_fps_mode(DisplayOptions.FPS_60)
	await _wait(1.5)
	_report("mode_60")
	opt.set_fps_mode(DisplayOptions.FPS_UNLIMITED)
	await _wait(1.5)
	_report("unlimited")
	opt.set_fps_mode(DisplayOptions.FPS_FOLLOW)
	await _wait(1.5)
	_report("follow_again")
	opt.set_fullscreen(true)
	await _wait(1.2)
	_report("fullscreen_on")
	var key := InputEventKey.new()
	key.keycode = KEY_F11
	key.physical_keycode = KEY_F11
	key.pressed = true
	Input.parse_input_event(key)
	await _wait(1.2)
	_report("after_f11")
	if opt.fullscreen:
		print("DISPLAY_TEST_ERROR F11 did not exit fullscreen")
		quit(1)
		return

	change_scene_to_file("res://scenes/main_menu.tscn")
	await _wait(0.6)
	var menu = current_scene
	print("DISPLAY_TEST menu_default selected=%d fullscreen=%s hint=%s" % [
		menu._fps_option.selected, str(menu._fullscreen_check.button_pressed), menu._display_hint.text])
	menu._fps_option.select(1)
	menu._fps_option.item_selected.emit(1)
	await _wait(0.8)
	print("DISPLAY_TEST menu_60 mode=%s max_fps=%d selected=%d hint=%s" % [
		opt.fps_mode, Engine.max_fps, menu._fps_option.selected, menu._display_hint.text])
	menu._fps_option.select(2)
	menu._fps_option.item_selected.emit(2)
	await _wait(0.8)
	print("DISPLAY_TEST menu_unlimited mode=%s max_fps=%d selected=%d" % [
		opt.fps_mode, Engine.max_fps, menu._fps_option.selected])
	menu._fps_option.select(0)
	menu._fps_option.item_selected.emit(0)
	await _wait(0.8)
	menu._fullscreen_check.button_pressed = true
	await _wait(1.0)
	print("DISPLAY_TEST menu_fullscreen flag=%s window_mode=%d checkbox=%s" % [
		str(opt.fullscreen), DisplayServer.window_get_mode(), str(menu._fullscreen_check.button_pressed)])
	opt.set_fullscreen(false)
	await _wait(0.8)
	print("DISPLAY_TEST menu_final mode=%s fullscreen=%s window_mode=%d" % [
		opt.fps_mode, str(opt.fullscreen), DisplayServer.window_get_mode()])
	print("DISPLAY_TEST DONE")
	quit(0)
