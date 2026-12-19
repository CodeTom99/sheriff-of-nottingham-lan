extends SceneTree
## v1.2 Net cleanup test: when the host's reconnect grace expires, the game
## aborts back to the lobby, the missing seat is removed and the host save is
## discarded (no resumable ghost session is left behind).
## Run:
##   godot --headless --path game --script res://tests/test_net_timeout_abort.gd

const TEST_PORT := 24645
const HOST_FILE := "user://host_session.json"
const CLIENT_FILE := "user://client_session.json"

var net
var failures: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("net_timeout_abort: " + message)


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if predicate.call():
			return true
	return false


func _cleanup_files() -> void:
	for path in [HOST_FILE, CLIENT_FILE, HOST_FILE + ".tmp", CLIENT_FILE + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.ai_step_delay_ms = 40
	net.host_reconnect_grace_ms = 120000
	_cleanup_files()
	var error: String = net.host_game("AbortHost", TEST_PORT)
	if error.is_empty():
		error = net.add_bot(1)
	if not error.is_empty():
		_check(false, "setup: " + error)
		quit(1)
		return
	# Stand in for a real human client that joined and readied up (the network
	# disconnect path itself is covered by the multi-process room/restore tests).
	net.lobby_players.append({"peer_id": 0, "name": "GhostGuest", "is_bot": false, "ready": true})
	_check(net.all_humans_ready(), "fake human counts as ready")
	error = net.start_game()
	if not error.is_empty():
		_check(false, "start_game: " + error)
		net.leave_session()
		quit(1)
		return
	_check(net.is_host and net.game_active, "host game active")
	_check(net.has_saved_host_session(), "host save exists for the active match")
	# Simulate the grace timer expiring for the disconnected human seat.
	net._disconnected_indices.append(2)
	net._host_grace_deadline_ms = Time.get_ticks_msec() + 180
	_check(net.is_game_paused(), "host pauses for the disconnected seat")
	var aborted: bool = await _wait_until(func() -> bool: return not net.game_active and net.is_host, 5000)
	_check(aborted, "grace expiry aborts the match back to the lobby")
	_check(not net.has_saved_host_session(), "timeout abort discards the host save")
	_check(not FileAccess.file_exists(HOST_FILE), "host save file is removed on abort")
	_check(not net.is_game_paused(), "pause state cleared after abort")
	_check(net._disconnected_indices.is_empty(), "disconnected seat list cleared")
	_check(net.lobby_players.size() == 2, "timed-out seat removed; host + bot remain: " + str(net.lobby_players))
	_check(net.local_view.is_empty(), "match view cleared on abort")
	_check(net.lobby_players.size() == 2 and not net.is_bot_player(0), "host still seated")
	# Let the deferred lobby scene load settle, then leave cleanly.
	await create_timer(0.4).timeout
	_check(net.is_host and not net.game_active, "host stays in the lobby after abort")
	net.leave_session()
	await _wait_until(func() -> bool: return not net.is_host, 3000)
	_cleanup_files()
	var ok := failures.is_empty()
	print("NET_TIMEOUT_ABORT_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)
