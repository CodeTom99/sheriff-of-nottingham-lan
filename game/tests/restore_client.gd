extends SceneTree
## Client side of the v1.2 host-crash/restore e2e. Joins the password-protected
## room, readies up, plays a while, then after the host drops it waits for the
## restored host on the same port and verifies that automatic token reconnect
## restores the original seat and the exact pre-crash round/log snapshot.
##   godot --headless --path game --script res://tests/restore_client.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24643
const PASSWORD := "roompass"
const FINGERPRINT_FILE := "user://restore_e2e_fingerprint.json"

var net
var failures: Array = []
var reconnect_events: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("restore_client: " + message)


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if predicate.call():
			return true
	return false


func _finish() -> void:
	if net != null:
		if net.is_client or net.is_host:
			net.leave_session()
			await create_timer(0.3).timeout
		net.discard_saved_client_session()
		net.discard_saved_host_session()
	var ok := failures.is_empty()
	print("RESTORE_CLIENT_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.client_reconnect_timeout_ms = 55000
	net.reconnect_initial_delay_ms = 150
	net.reconnect_retry_ms = 200
	net.connect("reconnect_state_changed", func(reconnecting: bool, message: String) -> void: reconnect_events.append([reconnecting, message]))
	create_timer(85.0).timeout.connect(func() -> void: print("RESTORE_CLIENT_TIMEOUT"); quit(1))
	var join_error: String = net.join_game("127.0.0.1", TEST_PORT, "RestoreGuest", PASSWORD)
	if not join_error.is_empty():
		_check(false, "join_game failed: " + join_error)
		await _finish()
		return
	if not await _wait_until(func() -> bool: return net.is_client and net.my_index > 0, 15000):
		_check(false, "did not get a lobby seat")
		await _finish()
		return
	_check(net.has_room_password(), "client: password-protected room flag visible")
	_check(not JSON.stringify(net.lobby_players).contains(PASSWORD), "client: plaintext password not in lobby state")
	var ready_error: String = net.set_ready(true)
	_check(ready_error.is_empty(), "client: set_ready(true): " + ready_error)
	if not await _wait_until(func() -> bool: return bool(net.lobby_players[net.my_index].get("ready", false)), 8000):
		_check(false, "client: ready flag did not sync from the host")
		await _finish()
		return
	if not await _wait_until(func() -> bool: return net.game_active and not net.local_view.is_empty(), 20000):
		_check(false, "game did not start")
		await _finish()
		return
	var original_index: int = int(net.my_index)
	var old_peer: int = int(net.multiplayer.get_unique_id())
	print("RESTORE_CLIENT_IN_GAME index=", original_index, " peer=", old_peer, " round=", net.local_view.get("round", 0))
	# Play until the host crashes (server_disconnected -> auto reconnect).
	var saw_disconnect := false
	var play_deadline := Time.get_ticks_msec() + 45000
	while Time.get_ticks_msec() < play_deadline:
		await create_timer(0.02).timeout
		if net.is_reconnecting():
			saw_disconnect = true
			break
		if not net.is_client:
			break
		if not net.game_active or net.local_view.is_empty():
			continue
		if str(net.local_view.get("phase", "")) == "game_over":
			break
		var action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
	_check(saw_disconnect, "client: noticed host loss and started auto reconnect")
	if not saw_disconnect:
		await _finish()
		return
	print("RESTORE_CLIENT_RECONNECTING index=", original_index)
	var reconnected: bool = await _wait_until(func() -> bool:
		return not net.is_reconnecting() and net.is_client and net.game_active and not net.local_view.is_empty() \
			and not bool(net.local_view.get("net", {}).get("paused", true)), 60000)
	_check(reconnected, "client: auto reconnect reached the restored host and got a view")
	if not reconnected:
		await _finish()
		return
	await create_timer(0.25).timeout
	var new_peer: int = int(net.multiplayer.get_unique_id())
	var index_ok: bool = int(net.my_index) == original_index and int(net.local_view.get("you", -1)) == original_index
	var seat_ok: bool = original_index < net.lobby_players.size() and int(net.lobby_players[original_index].get("peer_id", 0)) == new_peer \
		and str(net.lobby_players[original_index].get("name", "")) == "RestoreGuest"
	var state_ok: bool = not net.is_reconnecting() and not net.is_game_paused() and not bool(net.local_view.get("net", {}).get("paused", true))
	_check(index_ok, "client: original seat/view index restored")
	_check(seat_ok, "client: lobby seat rebound to the new peer id")
	_check(state_ok, "client: reconnected view is not paused")
	var fp: Dictionary = net._parse_json(FileAccess.get_file_as_string(FINGERPRINT_FILE)) if FileAccess.file_exists(FINGERPRINT_FILE) else {}
	_check(not fp.is_empty(), "client: pre-crash fingerprint readable")
	var fp_view: Dictionary = fp.get("view", {})
	var fp_round: int = int(fp.get("round", -1))
	var fp_log: Variant = fp_view.get("log")
	var log_ok: bool = JSON.stringify(net.local_view.get("log")) == JSON.stringify(fp_log)
	var round_ok: bool = int(net.local_view.get("round", -1)) == fp_round
	# The host may already have resumed AI turns after the rejoin; allow a
	# post-rejoin view only if it still contains the pre-crash log as a prefix.
	if not log_ok and fp_log is Array:
		var current_log: Array = net.local_view.get("log", [])
		log_ok = current_log.size() >= (fp_log as Array).size() and JSON.stringify(current_log.slice(0, (fp_log as Array).size())) == JSON.stringify(fp_log)
	_check(round_ok or int(net.local_view.get("round", 0)) >= fp_round, "client: round matches or continues the snapshot")
	_check(log_ok, "client: restored log matches the pre-crash snapshot")
	_check(net.has_saved_client_session(), "client: resume file still present while in the restored match")
	print("RESTORE_CLIENT_RECONNECTED index=", net.my_index, " old_peer=", old_peer, " new_peer=", new_peer,
		" round=", net.local_view.get("round", 0), " log=", (net.local_view.get("log", []) as Array).size(),
		" snapshot_round=", fp_round, " snapshot_log=", (fp_log as Array).size() if fp_log is Array else -1)
	# The resumed client can act again: pump its own seat (and let the host/AI
	# act) until the log advances past the snapshot.
	var before_resume_log: int = (net.local_view.get("log", []) as Array).size()
	var played_after_resume := false
	var resume_play_deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < resume_play_deadline:
		await create_timer(0.02).timeout
		if net.is_reconnecting() or not net.is_client:
			break
		if (net.local_view.get("log", []) as Array).size() > before_resume_log:
			played_after_resume = true
			break
		var resumed_action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not resumed_action.is_empty():
			net.submit_action(resumed_action)
	_check(played_after_resume, "client: the resumed match keeps advancing after reconnect")
	await create_timer(0.9).timeout
	net.discard_saved_client_session()
	# Exit abruptly (no leave_session): the host sees the disconnect, pauses and
	# then verifies the restored game; a voluntary leave would abort to lobby.
	var ok := failures.is_empty()
	print("RESTORE_CLIENT_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)
