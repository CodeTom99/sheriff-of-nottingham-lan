extends SceneTree
## Host side of the v1.2 room protocol test: password gate, ready-up gate,
## kick (only host, only lobby, not self, not bots) and in-game kick rejection.
## Run together with room_protocol_client.gd (roles: wrong / ready / kick):
##   godot --headless --path game --script res://tests/room_protocol_host.gd
##   godot --headless --path game --script res://tests/room_protocol_client.gd -- wrong
##   godot --headless --path game --script res://tests/room_protocol_client.gd -- ready
##   godot --headless --path game --script res://tests/room_protocol_client.gd -- kick

const TEST_PORT := 24642
const PASSWORD := "secret24"

var net
var failures: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("room_protocol_host: " + message)


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if predicate.call():
			return true
	return false


func _seat_index(player_name: String) -> int:
	for index in range(net.lobby_players.size()):
		if net.is_bot_player(index):
			continue
		if str(net.lobby_players[index].get("name", "")) == player_name:
			return index
	return -1


func _finish() -> void:
	if net != null:
		net.discard_saved_host_session()
		net.discard_saved_client_session()
		if net.is_host or net.is_client:
			net.leave_session()
			await create_timer(0.35).timeout
		if net.is_host or net.is_client:
			net._reset_network_state()
	var ok := failures.is_empty()
	print("ROOM_PROTOCOL_HOST_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.ai_step_delay_ms = 40
	net.host_reconnect_grace_ms = 5000
	create_timer(60.0).timeout.connect(func() -> void: print("ROOM_PROTOCOL_HOST_TIMEOUT"); quit(1))
	for path in ["user://host_session.json", "user://host_session.json.tmp", "user://client_session.json", "user://client_session.json.tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var host_error: String = net.host_game("ProtoHost", TEST_PORT, PASSWORD)
	if not host_error.is_empty():
		_check(false, "host_game failed: " + host_error)
		await _finish()
		return
	_check(net.has_room_password(), "host: has_room_password() true")
	_check(bool(net.lobby_players[0].get("ready", false)), "host: host auto-ready")
	_check(net.BOT_DIFFICULTY_NAMES.size() == 6, "host: 6 bot difficulty names")
	var bot_error: String = net.add_bot(5)
	_check(bot_error.is_empty(), "host: add_bot(5): " + bot_error)
	_check(int(net.lobby_players[1].get("bot_difficulty", -1)) == 5, "host: difficulty 5 accepted")
	_check(bool(net.lobby_players[1].get("ready", false)), "host: bot auto-ready")
	_check(net.all_humans_ready(), "host: host + bot are all ready before guests arrive")
	print("ROOM_PROTOCOL_HOST_READY port=", TEST_PORT)

	# Wait for both correctly-passworded guests (wrong-password guest never seats).
	if not await _wait_until(func() -> bool: return net.lobby_players.size() >= 4, 25000):
		_check(false, "both guests did not join: players=%s" % str(net.lobby_players))
		await _finish()
		return
	var guest1 := _seat_index("ReadyGuest")
	var guest2 := _seat_index("KickGuest")
	_check(guest1 >= 0 and guest2 >= 0, "both named guests seated: %s" % str(net.lobby_players))
	if guest1 < 0 or guest2 < 0:
		await _finish()
		return
	print("ROOM_PROTOCOL_HOST_SEATED ready_index=", guest1, " kick_index=", guest2, " size=", net.lobby_players.size())
	_check(not bool(net.lobby_players[guest2].get("ready", false)), "host: freshly joined human starts unready")
	_check(not net.all_humans_ready(), "host: unready human makes all_humans_ready false")
	var gate_error: String = net.start_game()
	_check(gate_error.contains("未准备") and gate_error.contains("KickGuest"), "host: start_game blocked by unready guest: " + gate_error)
	_check(not net.game_active and not net.has_saved_host_session(), "host: blocked start creates no match/save")
	print("ROOM_PROTOCOL_HOST_START_GATE error=", gate_error)

	if not await _wait_until(func() -> bool: return bool(net.lobby_players[guest1].get("ready", false)), 12000):
		_check(false, "ReadyGuest never readied up")
		await _finish()
		return
	_check(not net.all_humans_ready(), "host: one ready + one unready human is not all ready")
	_check(bool(net.lobby_players[guest1].get("ready", false)), "host: guest1 ready flag visible")
	var gate_error2: String = net.start_game()
	_check(gate_error2.contains("未准备") and gate_error2.contains("KickGuest"), "host: start still blocked by guest2: " + gate_error2)
	print("ROOM_PROTOCOL_HOST_START_GATE2 error=", gate_error2)

	# Kick validation and kick itself.
	_check(not net.kick_player(0).is_empty(), "host: cannot kick self")
	_check(not net.kick_player(1).is_empty(), "host: cannot kick a bot via kick_player")
	_check(not net.kick_player(99).is_empty(), "host: invalid kick index rejected")
	var old_peer2: int = int(net.peer_id_for_player(guest2))
	var kick_error: String = net.kick_player(guest2)
	_check(kick_error.is_empty(), "host: kick guest2: " + kick_error)
	_check(net.lobby_players.size() == 3, "host: kicked seat removed")
	_check(net._index_for_peer(old_peer2) < 0, "host: kicked peer no longer maps to a seat")
	_check(_seat_index("KickGuest") < 0, "host: KickGuest removed from lobby state")
	_check(net.all_humans_ready(), "host: host + ready guest are now all ready")
	print("ROOM_PROTOCOL_HOST_KICKED size=", net.lobby_players.size())

	# Guest1 must observe the removal through the lobby sync.
	# (Guest1 waits for lobby_players.size() == 3 on its own; host just waits a moment.)
	await create_timer(0.4).timeout

	var start_error: String = net.start_game()
	if not start_error.is_empty():
		_check(false, "host: start after ready + kick failed: " + start_error)
		await _finish()
		return
	_check(not net.local_view.is_empty(), "host: local view available after start")
	print("ROOM_PROTOCOL_HOST_STARTED phase=", net.local_view.get("phase", ""), " round=", net.local_view.get("round", 0))

	# Kick is not allowed once the game is running.
	var in_game_kick: String = net.kick_player(_seat_index("ReadyGuest"))
	_check(not in_game_kick.is_empty() and in_game_kick.contains("对局"), "host: in-game kick rejected with clear error: " + in_game_kick)
	_check(not net.kick_player(1).is_empty(), "host: in-game kick of bot rejected")
	_check(not net.kick_player(0).is_empty(), "host: in-game kick of self rejected")
	_check(net.lobby_players.size() == 3, "host: rejected kicks leave lobby intact")
	print("ROOM_PROTOCOL_HOST_INGAME_KICK_REJECTED error=", in_game_kick)

	# ReadyGuest sees the started match, prints its OK and exits abruptly.
	# The host notices the disconnect and pauses the match.
	var saw_guest_leave: bool = await _wait_until(func() -> bool: return net._disconnected_indices.has(_seat_index("ReadyGuest")), 20000)
	_check(saw_guest_leave, "host: ReadyGuest reached the game then disconnected")
	_check(net.is_game_paused(), "host: game pauses while the only human guest is disconnected")
	print("ROOM_PROTOCOL_HOST_SAW_GUEST_DISCONNECT disconnected=", net._disconnected_indices)
	await create_timer(0.15).timeout
	net.leave_session()
	await _wait_until(func() -> bool: return not net.is_host, 3000)
	_check(not net.has_saved_host_session(), "host: voluntary leave clears the host save")
	await _finish()
