extends SceneTree
## v1.2 main-menu integration: a restarted client sees "继续上一局", presses
## the real resume button, and lands back at the original seat via game_started.
## Used with resume_host.gd + resume_client_a.gd (port 24644).

const BotLogic = preload("res://tests/net_bot_logic.gd")
const FINGERPRINT_FILE := "user://resume_e2e_fingerprint.json"

var net
var failures: Array = []
var last_resume_started_ms := 0


func _initialize() -> void:
	call_deferred("_run")


func _wait_scene(path: String, timeout_ms: int) -> bool:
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
	net = root.get_node("Net")
	net.client_reconnect_timeout_ms = 30000
	net.reconnect_initial_delay_ms = 150
	net.reconnect_retry_ms = 250
	change_scene_to_file("res://scenes/main_menu.tscn")
	if not await _wait_scene("res://scenes/main_menu.tscn", 6000):
		print("RESUME_UI_CLIENT_FAILED menu")
		quit(1)
		return
	var menu = current_scene
	# Wait for the host to notice client A's drop and write the snapshot, so the
	# saved seat is actually resumable before pressing the button.
	if not await _wait_until(func() -> bool: return FileAccess.file_exists(FINGERPRINT_FILE), 40000):
		failures.append("fingerprint was never written by host")
	if not menu._resume_box.visible or menu._resume_client_button == null:
		failures.append("main menu did not show the client resume row")
	elif not menu._resume_client_label.text.contains("上次对局"):
		failures.append("client resume label missing")
	if menu._resume_client_button == null or not menu._resume_client_button.text.contains("继续上一局"):
		failures.append("client resume button text unexpected")
	var fp: Dictionary = net._parse_json(FileAccess.get_file_as_string(FINGERPRINT_FILE))
	last_resume_started_ms = Time.get_ticks_msec()
	if menu._resume_client_button != null:
		menu._resume_client_button.pressed.emit()
	if not await _wait_scene("res://scenes/game_table.tscn", 30000):
		failures.append("pressing resume did not switch to the game table")
	else:
		if not net.is_client or not net.game_active or net.local_view.is_empty():
			failures.append("client net state not active after resume")
		else:
			if int(net.local_view.get("round", -1)) != int(fp.get("round", -2)):
				failures.append("resumed round mismatch")
			if JSON.stringify(net.local_view.get("log", [])) != JSON.stringify(fp.get("log", [])):
				failures.append("resumed log mismatch")
			if int(net.my_index) != int(fp.get("client_seat", -2)):
				failures.append("resumed seat index mismatch")
			print("RESUME_UI_CLIENT_SNAPSHOT index=", net.my_index, " round=", net.local_view.get("round", 0),
				" log=", (net.local_view.get("log", []) as Array).size())
	# Let the host see the resumed game advance, then exit without leave_session
	# so the host can confirm the seat drops again.
	var before_log: int = (net.local_view.get("log", []) as Array).size()
	var grew := false
	var deadline := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < deadline and net.is_client and net.game_active:
		await create_timer(0.03).timeout
		if not net.local_view.is_empty() and (net.local_view.get("log", []) as Array).size() > before_log:
			grew = true
			break
		var action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
	if not grew:
		failures.append("resumed game did not keep advancing")
	await create_timer(0.35).timeout
	net.discard_saved_client_session()
	var ok := failures.is_empty()
	print("RESUME_UI_CLIENT_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)
