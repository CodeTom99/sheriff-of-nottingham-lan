extends SceneTree
## Client B of the v1.2 cold-resume e2e: a fresh process (no join_game call)
## resumes the match from user://client_session.json via
## resume_saved_client_session(), using the old seat token from client A.
## It must land on the original seat, get the same round/log snapshot and
## emit resume_succeeded + game_started for the main menu.
##   godot --headless --path game --script res://tests/resume_client_b.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24644
const FINGERPRINT_FILE := "user://resume_e2e_fingerprint.json"

var net
var failures: Array = []
var resume_succeeded_events: Array = []
var game_started_events: Array = []
var resume_failed_events: Array = []
var join_failed_events: Array = []
var resumed_view: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("resume_client_b: " + message)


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
	print("RESUME_CLIENT_B_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.client_reconnect_timeout_ms = 30000
	net.reconnect_initial_delay_ms = 120
	net.reconnect_retry_ms = 200
	net.resume_succeeded.connect(func() -> void:
		resume_succeeded_events.append(true)
		resumed_view = net.local_view.duplicate(true))
	net.game_started.connect(func() -> void: game_started_events.append(true))
	net.resume_failed.connect(func(message: String) -> void: resume_failed_events.append(message))
	net.join_failed.connect(func(message: String) -> void: join_failed_events.append(message))
	create_timer(75.0).timeout.connect(func() -> void: print("RESUME_CLIENT_B_TIMEOUT"); quit(1))
	# Client A already exited. Wait until the host has noticed and written the
	# post-drop snapshot (it also pauses the match at that moment).
	if not await _wait_until(func() -> bool: return FileAccess.file_exists(FINGERPRINT_FILE), 40000):
		_check(false, "resume snapshot was never written by the host")
		await _finish()
		return
	var fp: Dictionary = net._parse_json(FileAccess.get_file_as_string(FINGERPRINT_FILE))
	_check(not fp.is_empty(), "resume fingerprint readable")
	if fp.is_empty():
		await _finish()
		return
	var fp_round: int = int(fp.get("round", -1))
	var fp_log: Array = fp.get("log", [])
	var fp_seat: int = int(fp.get("client_seat", -1))
	_check(not net.is_client and not net.is_host, "client B starts with no live session")
	_check(net.has_saved_client_session(), "client B: saved client session offered (no join_game call)")
	var saved: Dictionary = net.get_saved_client_session()
	_check(str(saved.get("host_ip", "")) == "127.0.0.1", "client B: saved host_ip")
	_check(int(saved.get("port", 0)) == TEST_PORT, "client B: saved port")
	_check(str(saved.get("name", "")) == "ResumeGuest", "client B: saved name")
	_check(str(saved.get("token", "")).length() == 32, "client B: saved token present")
	_check(int(saved.get("timestamp", 0)) > 0, "client B: saved timestamp")
	var resume_error: String = net.resume_saved_client_session()
	_check(resume_error.is_empty(), "client B: resume_saved_client_session dials: " + resume_error)
	if not resume_error.is_empty():
		await _finish()
		return
	_check(net.is_client and net.is_reconnecting(), "client B: enters reconnecting state")
	_check(not net.game_active, "client B: not active until the host accepts the seat")
	var succeeded: bool = await _wait_until(func() -> bool: return not resume_succeeded_events.is_empty(), 30000)
	_check(succeeded, "client B: resume_succeeded emitted")
	_check(join_failed_events.is_empty(), "client B: no join_failed during resume (got %s)" % str(join_failed_events))
	_check(resume_failed_events.is_empty(), "client B: no resume_failed during resume (got %s)" % str(resume_failed_events))
	if not succeeded:
		await _finish()
		return
	await create_timer(0.1).timeout
	_check(not game_started_events.is_empty(), "client B: game_started emitted for the main menu")
	_check(not net.is_reconnecting(), "client B: no longer reconnecting")
	_check(net.is_client and net.game_active, "client B: active client session")
	_check(not net.is_game_paused(), "client B: seat is not paused after resume")
	_check(int(net.my_index) == fp_seat and int(net.local_view.get("you", -1)) == fp_seat, "client B: resumed the original seat index")
	_check(int(net.local_view.get("round", -1)) == fp_round, "client B: round equals the pre-resume snapshot")
	_check(JSON.stringify(resumed_view.get("log")) == JSON.stringify(fp_log), "client B: first resumed view has the exact snapshot log")
	_check(str(net.local_view.get("phase", "")) == str(fp.get("phase", "")), "client B: phase equals the snapshot")
	_check(net.lobby_players.size() == 3, "client B: lobby has the original 3 seats")
	if net.my_index >= 0 and net.my_index < net.lobby_players.size():
		_check(str(net.lobby_players[net.my_index].get("name", "")) == "ResumeGuest", "client B: seat name preserved")
		_check(bool(net.lobby_players[net.my_index].get("ready", false)), "client B: seat ready flag preserved")
	_check(net.has_room_password(), "client B: still-running host keeps the room password")
	_check(net.has_saved_client_session(), "client B: active match keeps the resume file")
	print("RESUME_CLIENT_B_SNAPSHOT_MATCH index=", net.my_index, " round=", net.local_view.get("round", 0),
		" log=", (net.local_view.get("log", []) as Array).size(), " snapshot_round=", fp_round, " snapshot_log=", fp_log.size())
	# The resumed client must be able to act again: pump its own seat and let
	# the host/AI act until the log advances past the snapshot.
	var before_live_log: int = (net.local_view.get("log", []) as Array).size()
	var live_grew := false
	var live_deadline := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < live_deadline:
		await create_timer(0.02).timeout
		if net.is_reconnecting() or not net.is_client:
			break
		if (net.local_view.get("log", []) as Array).size() > before_live_log:
			live_grew = true
			break
		var live_action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not live_action.is_empty():
			net.submit_action(live_action)
	_check(live_grew, "client B: the resumed match keeps advancing after cold resume")
	_check(not net.local_view.is_empty(), "client B: live views keep arriving after resume")
	_check((net.local_view.get("log", []) as Array).size() >= fp_log.size(), "client B: live log continues from the snapshot")
	print("RESUME_CLIENT_B_LIVE index=", net.my_index, " round=", net.local_view.get("round", 0), " log=", (net.local_view.get("log", []) as Array).size())
	await create_timer(0.3).timeout
	net.discard_saved_client_session()
	# Exit abruptly (no leave_session): the host notices the disconnect, pauses
	# and then verifies the resumed game had really come back to life.
	var ok := failures.is_empty()
	print("RESUME_CLIENT_B_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)
