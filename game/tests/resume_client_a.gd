extends SceneTree
## Client A of the v1.2 cold-resume e2e: joins the host normally, readies up,
## plays a while, then drops its ENet peer and exits WITHOUT leave_session()
## and WITHOUT discarding user://client_session.json. The next client process
## (resume_client_b.gd) uses that file to resume the seat.
##   godot --headless --path game --script res://tests/resume_client_a.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24644
const PASSWORD := "resumepass"

var net
var failures: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("resume_client_a: " + message)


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
			net._reset_network_state()
	var ok := failures.is_empty()
	print("RESUME_CLIENT_A_", "OK" if ok else "FAILED", " failures=", failures.size())
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	# No auto reconnect attempt before this process quits.
	net.reconnect_initial_delay_ms = 5000
	net.client_reconnect_timeout_ms = 30000
	create_timer(70.0).timeout.connect(func() -> void: print("RESUME_CLIENT_A_TIMEOUT"); quit(1))
	var error: String = net.join_game("127.0.0.1", TEST_PORT, "ResumeGuest", PASSWORD)
	if not error.is_empty():
		_check(false, "join_game failed: " + error)
		await _finish()
		return
	if not await _wait_until(func() -> bool: return net.is_client and net.my_index > 0, 15000):
		_check(false, "did not get a lobby seat")
		await _finish()
		return
	_check(net.has_room_password(), "client A: password-protected room flag visible")
	var ready_error: String = net.set_ready(true)
	_check(ready_error.is_empty(), "client A: set_ready(true): " + ready_error)
	if not await _wait_until(func() -> bool: return bool(net.lobby_players[net.my_index].get("ready", false)), 8000):
		_check(false, "client A: ready flag did not sync")
		await _finish()
		return
	if not await _wait_until(func() -> bool: return net.game_active and not net.local_view.is_empty(), 20000):
		_check(false, "client A: game did not start")
		await _finish()
		return
	var original_index: int = int(net.my_index)
	print("RESUME_CLIENT_A_IN_GAME index=", original_index, " peer=", int(net.multiplayer.get_unique_id()), " round=", net.local_view.get("round", 0))
	var played := false
	var play_deadline := Time.get_ticks_msec() + 40000
	while Time.get_ticks_msec() < play_deadline:
		await create_timer(0.02).timeout
		if not net.is_client or net.is_reconnecting():
			break
		if net.local_view.is_empty():
			continue
		if int(net.local_view.get("round", 0)) >= 2 and (net.local_view.get("log", []) as Array).size() >= 20:
			played = true
			break
		var action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
	_check(played, "client A played into round 2")
	_check(net.has_saved_client_session(), "client A: active match saved to user://client_session.json")
	var saved: Dictionary = net.get_saved_client_session()
	_check(str(saved.get("host_ip", "")) == "127.0.0.1" and int(saved.get("port", 0)) == TEST_PORT, "client A: saved host/port")
	_check(str(saved.get("name", "")) == "ResumeGuest" and str(saved.get("token", "")).length() == 32, "client A: saved name/token")
	_check(int(saved.get("timestamp", 0)) > 0, "client A: saved timestamp")
	print("RESUME_CLIENT_A_OK index=", original_index, " round=", net.local_view.get("round", 0), " log=", (net.local_view.get("log", []) as Array).size())
	# Drop the peer so the host notices immediately and pauses, then exit
	# without calling leave_session()/discard_saved_client_session().
	var peer = net.multiplayer.multiplayer_peer
	if peer != null:
		peer.close()
	await create_timer(0.25).timeout
	quit(0 if failures.is_empty() else 1)
