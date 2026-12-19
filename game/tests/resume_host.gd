extends SceneTree
## Host side of the v1.2 client cold-resume e2e. Stays alive across the
## client's restart: a real client joins, plays, drops; the host pauses and
## writes a snapshot; a second client process resumes from
## user://client_session.json with the old seat token and must get the same
## seat, round and log back. Run with resume_client_a.gd then resume_client_b.gd:
##   godot --headless --path game --script res://tests/resume_host.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24644
const PASSWORD := "resumepass"
const FINGERPRINT_FILE := "user://resume_e2e_fingerprint.json"

var net
var failures: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("resume_host: " + message)


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if predicate.call():
			return true
	return false


func _cleanup() -> void:
	for path in ["user://host_session.json", "user://host_session.json.tmp", "user://client_session.json", "user://client_session.json.tmp", FINGERPRINT_FILE]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _finish() -> void:
	if net != null:
		if net.is_host or net.is_client:
			net.leave_session()
			await create_timer(0.35).timeout
		if net.is_host or net.is_client:
			net._reset_network_state()
		net.discard_saved_host_session()
		net.discard_saved_client_session()
	_cleanup()
	var ok := failures.is_empty()
	print("RESUME_HOST_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.ai_step_delay_ms = 30
	net.bot_sheriff_offer_grace_ms = 80
	net.host_reconnect_grace_ms = 50000
	create_timer(80.0).timeout.connect(func() -> void: print("RESUME_HOST_TIMEOUT"); quit(1))
	_cleanup()
	var error: String = net.host_game("ResumeHost", TEST_PORT, PASSWORD)
	if error.is_empty():
		error = net.add_bot(1)
	if not error.is_empty():
		_check(false, "host setup failed: " + error)
		await _finish()
		return
	print("RESUME_HOST_READY port=", TEST_PORT)
	if not await _wait_until(func() -> bool: return net.lobby_players.size() >= 3, 20000):
		_check(false, "client A did not join")
		await _finish()
		return
	if not await _wait_until(func() -> bool: return net.all_humans_ready(), 15000):
		_check(false, "client A did not ready up")
		await _finish()
		return
	error = net.start_game()
	if not error.is_empty():
		_check(false, "start_game failed: " + error)
		await _finish()
		return
	var client_seat := -1
	for index in range(net.lobby_players.size()):
		if not net.is_bot_player(index) and str(net.lobby_players[index].get("name", "")) == "ResumeGuest":
			client_seat = index
	_check(client_seat > 0, "client A seat present")
	if client_seat < 0:
		await _finish()
		return
	print("RESUME_HOST_STARTED phase=", net.local_view.get("phase", ""), " round=", net.local_view.get("round", 0), " client_seat=", client_seat)
	# Play until client A drops its connection (it closes the peer after a few
	# actions, without calling leave_session()).
	var left := false
	var drive_deadline := Time.get_ticks_msec() + 45000
	while Time.get_ticks_msec() < drive_deadline:
		await create_timer(0.02).timeout
		if net._disconnected_indices.has(client_seat):
			left = true
			break
		if not net.is_host:
			break
		if net.local_view.is_empty():
			continue
		var action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
	_check(left, "client A disconnected and the host noticed")
	if not left:
		await _finish()
		return
	_check(net.is_game_paused(), "host pauses while client A is being resumed")
	_check(net._disconnected_indices.has(client_seat), "disconnected seat recorded")
	# Snapshot for client B; no awaits between reading the view and writing it.
	var snapshot := {
		"round": int(net.local_view.get("round", 0)),
		"phase": str(net.local_view.get("phase", "")),
		"log": net.local_view.get("log", []).duplicate(true),
		"log_count": (net.local_view.get("log", []) as Array).size(),
		"action_count": net._action_log.size(),
		"client_seat": client_seat,
		"client_name": "ResumeGuest",
	}
	var file := FileAccess.open(FINGERPRINT_FILE, FileAccess.WRITE)
	if file == null:
		_check(false, "could not write resume fingerprint")
		await _finish()
		return
	file.store_string(JSON.stringify(snapshot))
	file.close()
	# After the rejoin the AI must not instantly advance the state before
	# client B compares its first view to the snapshot.
	net.ai_step_delay_ms = 800
	print("RESUME_HOST_PAUSED round=", snapshot["round"], " phase=", snapshot["phase"], " log=", snapshot["log_count"], " actions=", snapshot["action_count"])

	var rejoined: bool = await _wait_until(func() -> bool: return net._disconnected_indices.is_empty(), 55000)
	_check(rejoined, "client B resumed the seat with the saved token")
	if not rejoined:
		await _finish()
		return
	_check(not net.is_game_paused(), "host resumes after client B reconnected")
	_check(not bool(net.local_view.get("net", {}).get("paused", true)), "host view reports unpaused after rejoin")
	_check(int(net.lobby_players[client_seat].get("peer_id", 0)) > 1, "client seat rebound to a live peer")
	_check(str(net.lobby_players[client_seat].get("name", "")) == "ResumeGuest", "seat name preserved across cold resume")
	_check(bool(net.lobby_players[client_seat].get("ready", false)), "seat ready flag preserved")
	_check(net.has_room_password(), "the still-running host keeps its room password")
	_check(net._match_tokens.size() == 2 and not str(net._match_tokens.get(client_seat, "")).is_empty(), "seat tokens still present")
	print("RESUME_HOST_REJOINED seat=", client_seat, " peer=", net.lobby_players[client_seat].get("peer_id", 0))

	# Keep the game moving while client B checks its first view and leaves.
	var before_log: int = (net.local_view.get("log", []) as Array).size()
	var client_left_again := false
	var play_deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < play_deadline:
		await create_timer(0.02).timeout
		if net._disconnected_indices.has(client_seat):
			client_left_again = true
			break
		if net.local_view.is_empty():
			continue
		var action2: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action2.is_empty():
			net.submit_action(action2)
	_check(client_left_again, "client B finished and left after resuming")
	_check((net.local_view.get("log", []) as Array).size() > before_log, "resumed game kept advancing after client B rejoined")
	print("RESUME_HOST_CONTINUED log=", before_log, "->", (net.local_view.get("log", []) as Array).size())
	await create_timer(0.2).timeout
	net.leave_session()
	await _wait_until(func() -> bool: return not net.is_host, 3000)
	_check(not net.has_saved_host_session(), "host leave clears the host save")
	await _finish()
