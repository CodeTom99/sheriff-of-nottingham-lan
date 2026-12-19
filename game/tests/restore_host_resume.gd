extends SceneTree
## Host phase 2 of the v1.2 host-crash/restore e2e. Restores the crashed
## session from user://host_session.json, verifies the replay equals the
## pre-crash snapshot (user://restore_e2e_fingerprint.json), waits for the
## still-running client to reconnect by seat token and checks the game resumes.
##   godot --headless --path game --script res://tests/restore_host_resume.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24643
const FINGERPRINT_FILE := "user://restore_e2e_fingerprint.json"

var net
var failures: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("restore_host_resume: " + message)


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
	print("RESTORE_HOST2_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.ai_step_delay_ms = 25
	net.bot_sheriff_offer_grace_ms = 80
	net.host_reconnect_grace_ms = 50000
	create_timer(80.0).timeout.connect(func() -> void: print("RESTORE_HOST2_TIMEOUT"); quit(1))
	_check(FileAccess.file_exists("user://host_session.json"), "crash left host_session.json on disk")
	_check(net.has_saved_host_session(), "has_saved_host_session() is true after crash")
	_check(FileAccess.file_exists(FINGERPRINT_FILE), "pre-crash fingerprint exists")
	if not FileAccess.file_exists(FINGERPRINT_FILE):
		await _finish()
		return
	var fp: Dictionary = net._parse_json(FileAccess.get_file_as_string(FINGERPRINT_FILE))
	var summary: Dictionary = net.get_saved_host_summary()
	_check(str(summary.get("host_name", "")) == "RestoreHost", "summary host_name")
	_check(int(summary.get("port", 0)) == TEST_PORT, "summary port")
	_check(int(summary.get("player_count", 0)) == 3, "summary player_count")
	_check(int(summary.get("human_count", 0)) == 2, "summary human_count")
	_check(int(summary.get("bot_count", 0)) == 1, "summary bot_count")
	_check(int(summary.get("action_count", -1)) == int(fp.get("action_count", -2)), "summary action_count matches crash snapshot")
	_check(int(summary.get("round", 0)) == int(fp.get("round", -1)), "summary round matches crash snapshot")
	_check(int(summary.get("action_count", 0)) > 0, "summary has recorded actions")
	print("RESTORE_HOST2_SUMMARY players=", summary.get("player_count"), " humans=", summary.get("human_count"), " bots=", summary.get("bot_count"),
		" round=", summary.get("round"), " actions=", summary.get("action_count"), " phase=", summary.get("phase", ""))

	var restore_error: String = net.restore_saved_host_session()
	if not restore_error.is_empty():
		_check(false, "restore_saved_host_session failed: " + restore_error)
		await _finish()
		return
	_check(net.is_host and net.game_active and not net.is_client, "restore: host session is active")
	_check(not net.local_view.is_empty(), "restore: local_view populated")
	_check(not net.has_room_password(), "restore: room password is not persisted")
	_check(net.lobby_players.size() == 3, "restore: three seats restored")
	var client_seat := -1
	for index in range(net.lobby_players.size()):
		if not net.is_bot_player(index) and str(net.lobby_players[index].get("name", "")) == "RestoreGuest":
			client_seat = index
	_check(client_seat > 0, "restore: client seat restored by name")
	if client_seat < 0:
		await _finish()
		return
	_check(int(net.lobby_players[client_seat].get("peer_id", -1)) == 0, "restore: disconnected human starts with peer_id 0")
	_check(bool(net.lobby_players[client_seat].get("ready", false)), "restore: human ready flag preserved")
	_check(net._disconnected_indices == [client_seat], "restore: other human seat marked disconnected: " + str(net._disconnected_indices))
	_check(net.is_game_paused(), "restore: game paused while waiting for the human")
	_check(str(net.local_view.get("net", {}).get("pause_reason", "")).contains("RestoreGuest"), "restore: pause reason names the missing human")
	_check(net._match_tokens.size() == 2, "restore: host + human tokens restored")
	_check(not str(net._match_tokens.get(client_seat, "")).is_empty(), "restore: client seat token present")
	_check(net._host_grace_deadline_ms > Time.get_ticks_msec(), "restore: reconnect grace deadline armed")

	# Replay equivalence: restored core view must equal the pre-crash snapshot.
	var restored_raw: Dictionary = net._parse_json(net._match_core.get_view(0))
	var fp_view: Dictionary = fp.get("view", {})
	_check(JSON.stringify(restored_raw) == JSON.stringify(fp_view), "restore: replayed core view exactly equals pre-crash snapshot")
	_check(int(net.local_view.get("round", 0)) == int(fp.get("round", -1)), "restore: round equals snapshot")
	_check(JSON.stringify(net.local_view.get("log")) == JSON.stringify(fp_view.get("log")), "restore: log equals snapshot")
	_check(int(net._action_log.size()) == int(fp.get("action_count", -1)), "restore: action log restored")
	print("RESTORE_HOST2_REPLAY_MATCH round=", restored_raw.get("round", 0), " phase=", restored_raw.get("phase", ""),
		" log=", (restored_raw.get("log", []) as Array).size(), " actions=", net._action_log.size())

	var reconnected: bool = await _wait_until(func() -> bool: return net._disconnected_indices.is_empty(), 55000)
	_check(reconnected, "client reconnected to the restored host by token")
	if not reconnected:
		await _finish()
		return
	_check(not net.is_game_paused(), "restore: game unpaused after the client rejoined")
	_check(not bool(net.local_view.get("net", {}).get("paused", true)), "restore: host view reports unpaused")
	_check(int(net.lobby_players[client_seat].get("peer_id", 0)) > 1, "restore: client peer id rebound to the original seat")
	_check(net._host_grace_deadline_ms == 0, "restore: grace deadline cleared after rejoin")
	_check(net.peer_id_for_player(client_seat) == int(net.lobby_players[client_seat].get("peer_id", 0)), "restore: seat <-> peer mapping consistent")
	_check(str(net.lobby_players[client_seat].get("name", "")) == "RestoreGuest", "restore: seat name unchanged")
	print("RESTORE_HOST2_CLIENT_RECONNECTED seat=", client_seat, " peer=", net.lobby_players[client_seat].get("peer_id", 0))

	# The restored game continues: host actions + AI must advance the log again.
	var before_log: int = (net.local_view.get("log", []) as Array).size()
	var continued := false
	var client_left_again := false
	var play_deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < play_deadline:
		await create_timer(0.02).timeout
		if net._disconnected_indices.has(client_seat):
			client_left_again = true
			break
		if net.local_view.is_empty():
			continue
		if (net.local_view.get("log", []) as Array).size() > before_log:
			continued = true
		# Keep acting until the client leaves: whoever's turn it is (host, AI
		# or the resumed client) must be able to move the game forward.
		var action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
	_check(continued, "restore: gameplay advances after the client reconnected")
	print("RESTORE_HOST2_CONTINUED log=", before_log, "->", (net.local_view.get("log", []) as Array).size(), " round=", net.local_view.get("round", 0))

	# The client prints RESTORE_CLIENT_OK, waits briefly, discards its resume
	# file and exits; the host sees that disconnect and leaves.
	if not client_left_again:
		client_left_again = await _wait_until(func() -> bool: return net._disconnected_indices.has(client_seat), 15000)
	_check(client_left_again, "client finished its checks and left the restored game")
	await create_timer(0.15).timeout
	net.leave_session()
	await _wait_until(func() -> bool: return not net.is_host, 3000)
	_check(not net.has_saved_host_session(), "restore: host leave clears the restored save")
	await _finish()
