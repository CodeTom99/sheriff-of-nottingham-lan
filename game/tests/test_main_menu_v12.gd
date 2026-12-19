extends SceneTree
## v1.2 main-menu integration: settings overlay (display + SFX) opens/closes
## without interfering with the existing display controls.

const Sfx = preload("res://scripts/sfx.gd")


func _initialize() -> void:
	call_deferred("_run")


func _wait_scene(path: String, timeout_ms: int = 6000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _run() -> void:
	await process_frame
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_scene("res://scenes/main_menu.tscn"):
		print("MAIN_MENU_V12_FAILED menu")
		quit(1)
		return
	var menu = current_scene
	var failures: Array = []
	if menu._settings_overlay == null or menu._settings_overlay.visible:
		failures.append("settings overlay should start hidden")
	if menu._fps_option == null or menu._fullscreen_check == null or menu._display_hint == null:
		failures.append("display controls should exist inside settings overlay")
	menu._open_settings()
	await process_frame
	if not menu._settings_overlay.visible:
		failures.append("settings overlay should open")
	if menu._sfx_check == null:
		failures.append("sfx toggle missing")
	else:
		var original := Sfx.is_enabled()
		menu._sfx_check.button_pressed = not original
		await process_frame
		if Sfx.is_enabled() == original:
			failures.append("sfx checkbox did not change Sfx state")
		menu._sfx_check.button_pressed = original
		await process_frame
		if Sfx.is_enabled() != original:
			failures.append("sfx state did not restore")
	menu._close_settings()
	await process_frame
	if menu._settings_overlay.visible:
		failures.append("settings overlay should close")
	if menu._password_edit == null or menu._password_edit.placeholder_text.is_empty():
		failures.append("optional password field missing")
	print("MAIN_MENU_V12_", "OK" if failures.is_empty() else "FAILED", " failures=", failures)
	quit(0 if failures.is_empty() else 1)
