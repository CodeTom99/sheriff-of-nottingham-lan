extends SceneTree
## Client side of the v1.2 room protocol test. Roles:
##   wrong -> joins with a wrong password and expects a clear join_failed
##   ready -> joins with the right password, starts unready, readies up,
##            sees the kicked guest disappear from the lobby, enters the game
##   kick  -> joins with the right password, never readies, gets kicked by the
##            host and returns to the main menu with the reason shown
## Run with room_protocol_host.gd.

const TEST_PORT := 24642
const PASSWORD := "secret24"

var net
var failures: Array = []
var kicked_reason := ""


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("room_protocol_client: " + message)


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if predicate.call():
			return true
	return false


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.reconnect_retry_ms = 200
	net.client_reconnect_timeout_ms = 15000
	create_timer(60.0).timeout.connect(func() -> void: print("ROOM_PROTOCOL_CLIENT_TIMEOUT"); quit(1))
	var args := OS.get_cmdline_user_args()
	var role := str(args[0]) if args.size() > 0 else "ready"
	match role:
		"wrong":
			await _run_wrong()
		"ready":
			await _run_ready()
		"kick":
			await _run_kick()
		_:
			_check(false, "unknown role: " + role)
	net.discard_saved_client_session()
	var ok := failures.is_empty()
	print("ROOM_PROTOCOL_CLIENT_", role.to_upper(), "_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)


func _run_wrong() -> void:
	var join_messages: Array = []
	var joined_signals: Array = []
	net.join_failed.connect(func(message: String) -> void: join_messages.append(message))
	net.joined_lobby.connect(func() -> void: joined_signals.append(true))
	var error: String = net.join_game("127.0.0.1", TEST_PORT, "WrongGuest", "wrong-password")
	_check(error.is_empty(), "wrong: join_game should dial: " + error)
	if not error.is_empty():
		return
	var answered: bool = await _wait_until(func() -> bool: return not join_messages.is_empty() or not joined_signals.is_empty(), 12000)
	_check(answered, "wrong: host should answer the join request")
	_check(joined_signals.is_empty(), "wrong: wrong password must not enter the lobby")
	_check(not join_messages.is_empty(), "wrong: join_failed emitted")
	if not join_messages.is_empty():
		var message := str(join_messages[0])
		_check(message.contains("密码"), "wrong: join_failed mentions the password: " + message)
		print("ROOM_PROTOCOL_WRONG_REJECTED message=", message)
	_check(not net.is_client and not net.is_host, "wrong: client state reset after rejection")
	_check(net.my_index == -1, "wrong: no seat assigned")
	_check(net.lobby_players.is_empty(), "wrong: lobby not populated")
	_check(not net.has_saved_client_session(), "wrong: no resume file left behind")


func _run_ready() -> void:
	var joined_signals: Array = []
	var join_errors: Array = []
	net.joined_lobby.connect(func() -> void: joined_signals.append(true))
	net.join_failed.connect(func(message: String) -> void: join_errors.append(message))
	var error: String = net.join_game("127.0.0.1", TEST_PORT, "ReadyGuest", PASSWORD)
	_check(error.is_empty(), "ready: join_game with correct password dials: " + error)
	if not error.is_empty():
		return
	var joined: bool = await _wait_until(func() -> bool: return not joined_signals.is_empty() or not join_errors.is_empty(), 15000)
	_check(joined, "ready: joined lobby (or got an error)")
	if not join_errors.is_empty():
		_check(false, "ready: join_failed: " + str(join_errors))
		return
	_check(net.is_client and net.my_index > 0, "ready: seated as a client")
	_check(net.has_room_password(), "ready: lobby exposes has_password flag")
	_check(not JSON.stringify(net.lobby_players).contains(PASSWORD), "ready: lobby state never contains the plaintext password")
	_check(not bool(net.lobby_players[net.my_index].get("ready", true)), "ready: new human starts unready")
	# Wait until both guests are visible, then give the host time to test the gate.
	var four_seats: bool = await _wait_until(func() -> bool: return net.lobby_players.size() >= 4, 12000)
	_check(four_seats, "ready: both guests visible in lobby")
	await create_timer(1.0).timeout
	_check(net.is_client and not net.game_active, "ready: game must not start while a human is unready")
	var ready_error: String = net.set_ready(true)
	_check(ready_error.is_empty(), "ready: set_ready(true) accepted: " + ready_error)
	var synced: bool = await _wait_until(func() -> bool: return bool(net.lobby_players[net.my_index].get("ready", false)), 8000)
	_check(synced, "ready: own ready flag synced back from host")
	# The host now kicks the other guest; all clients should see the lobby shrink.
	var shrunk: bool = await _wait_until(func() -> bool: return net.lobby_players.size() == 3, 18000)
	_check(shrunk, "ready: lobby shrank to 3 after host kicked the other guest")
	var kick_guest_gone := true
	for entry in net.lobby_players:
		if str(entry.get("name", "")) == "KickGuest":
			kick_guest_gone = false
	_check(kick_guest_gone, "ready: kicked guest disappeared from synced lobby")
	_check(net.all_humans_ready(), "ready: all remaining humans are ready")
	var started: bool = await _wait_until(func() -> bool: return net.is_client and net.game_active and not net.local_view.is_empty(), 25000)
	_check(started, "ready: host started the game once everyone was ready")
	if started:
		_check(str(net.local_view.get("phase", "")) != "", "ready: view has a phase")
		print("ROOM_PROTOCOL_READY_IN_GAME index=", net.my_index, " phase=", net.local_view.get("phase", ""), " round=", net.local_view.get("round", 0))
	# Leave abruptly (no leave_session): the host detects the disconnect and
	# verifies the game had really started for this guest.


func _run_kick() -> void:
	var joined_signals: Array = []
	var join_errors: Array = []
	net.joined_lobby.connect(func() -> void: joined_signals.append(true))
	net.join_failed.connect(func(message: String) -> void: join_errors.append(message))
	net.kicked.connect(func(reason: String) -> void: kicked_reason = reason)
	var error: String = net.join_game("127.0.0.1", TEST_PORT, "KickGuest", PASSWORD)
	_check(error.is_empty(), "kick: join_game with correct password dials: " + error)
	if not error.is_empty():
		return
	var joined: bool = await _wait_until(func() -> bool: return not joined_signals.is_empty() or not join_errors.is_empty(), 15000)
	_check(joined, "kick: joined lobby (or got an error)")
	if not join_errors.is_empty():
		_check(false, "kick: join_failed: " + str(join_errors))
		return
	_check(net.is_client and net.my_index > 0, "kick: seated as a client")
	_check(not bool(net.lobby_players[net.my_index].get("ready", true)), "kick: this guest never readies up")
	_check(not net.has_saved_client_session(), "kick: lobby seat does not create a resume file")
	var got_kicked: bool = await _wait_until(func() -> bool: return not kicked_reason.is_empty(), 20000)
	_check(got_kicked, "kick: _client_kicked RPC arrived")
	if got_kicked:
		_check(kicked_reason.contains("移出"), "kick: reason explains the removal: " + kicked_reason)
		print("ROOM_PROTOCOL_KICKED reason=", kicked_reason)
	_check(await _wait_until(func() -> bool: return not net.is_client and not net.is_host, 4000), "kick: client session reset")
	_check(net.lobby_players.is_empty(), "kick: lobby state cleared after kick")
	_check(not net.has_saved_client_session(), "kick: no client resume save left")
	_check(not net.is_reconnecting(), "kick: kicked client does not try to auto-reconnect")
	# The kicked client should land on the main menu with the reason shown.
	var menu_loaded: bool = await _wait_until(func() -> bool: return current_scene != null and current_scene.scene_file_path == "res://scenes/main_menu.tscn", 6000)
	_check(menu_loaded, "kick: returned to the main menu")
	if menu_loaded and current_scene != null:
		var status_label: Variant = current_scene.get("_status_label")
		if status_label != null:
			var status_text := str(status_label.get("text"))
			_check(status_text.contains("移出"), "kick: main menu shows the kick reason: " + status_text)
