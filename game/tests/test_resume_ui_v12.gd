extends SceneTree
## v1.2 main-menu integration: a saved host session shows the resume row, and
## pressing "恢复上一局" restores the game and switches to the table.

const TEST_PORT := 24634


func _initialize() -> void:
	call_deferred("_run")


func _wait_for_scene(path: String, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return false


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		if predicate.call():
			return true
	return false


func _run() -> void:
	await process_frame
	var net = root.get_node("Net")
	var failures: Array = []
	var save_backup := "user://_resume_ui_backup.json"
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_for_scene("res://scenes/main_menu.tscn", 6000):
		print("RESUME_UI_FAILED menu")
		quit(1)
		return
	var menu = current_scene
	menu._name_edit.text = "ResumeHost"
	menu._port_spin.value = TEST_PORT
	menu._on_host_pressed()
	if not await _wait_for_scene("res://scenes/lobby.tscn", 6000):
		print("RESUME_UI_FAILED lobby")
		quit(1)
		return
	var lobby = current_scene
	lobby._on_add_bot_pressed()
	lobby._on_add_bot_pressed()
	if not await _wait_until(func() -> bool: return net.lobby_players.size() == 3 and net.all_humans_ready(), 5000):
		failures.append("lobby did not reach 3 auto-ready seats")
	lobby._on_start_pressed()
	if not await _wait_for_scene("res://scenes/game_table.tscn", 8000):
		print("RESUME_UI_FAILED table; failures=", failures)
		quit(1)
		return
	if not await _wait_until(func() -> bool: return not net.local_view.is_empty() and net.has_saved_host_session(), 5000):
		failures.append("host session file was not written")
	var before_round := int(net.local_view.get("round", 0))
	var before_log: int = (net.local_view.get("log", []) as Array).size()
	var saved_text := FileAccess.get_file_as_string(net.HOST_SESSION_PATH)
	if saved_text.is_empty():
		failures.append("host session file empty")
	var write := FileAccess.open(save_backup, FileAccess.WRITE)
	if write != null:
		write.store_string(saved_text)
		write.close()
	# Simulate a crash by leaving normally (clears the server/save), then put the
	# saved session file back as if the process had been killed mid-game.
	net.leave_session()
	await create_timer(0.25).timeout
	if net.has_saved_host_session():
		net.discard_saved_host_session()
	var copy_write := FileAccess.open(net.HOST_SESSION_PATH, FileAccess.WRITE)
	if copy_write != null:
		copy_write.store_string(saved_text)
		copy_write.close()
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_for_scene("res://scenes/main_menu.tscn", 6000):
		print("RESUME_UI_FAILED menu reload")
		quit(1)
		return
	menu = current_scene
	await create_timer(0.2).timeout
	if not menu._resume_box.visible or menu._resume_mode != "host":
		failures.append("main menu did not show the host resume row")
	if not menu._resume_label.text.contains("未完成的房主对局"):
		failures.append("resume label should mention the unfinished host game")
	if not menu._resume_button.text.contains("恢复上一局"):
		failures.append("resume button text unexpected")
	menu._on_resume_pressed()
	if not await _wait_for_scene("res://scenes/game_table.tscn", 8000):
		failures.append("pressing resume did not switch to the game table")
	elif net.local_view.is_empty() or not net.game_active:
		failures.append("restored net state is empty")
	else:
		if int(net.local_view.get("round", -1)) != before_round:
			failures.append("restored round mismatch")
		if (net.local_view.get("log", []) as Array).size() != before_log:
			failures.append("restored log length mismatch")
	net.leave_session()
	await create_timer(0.25).timeout
	net.discard_saved_host_session()
	net.discard_saved_client_session()
	if FileAccess.file_exists(save_backup):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_backup))
	print("RESUME_UI_", "OK" if failures.is_empty() else "FAILED", " failures=", failures, " round=", before_round, " log=", before_log)
	quit(0 if failures.is_empty() else 1)
