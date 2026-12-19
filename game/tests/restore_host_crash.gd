extends SceneTree
## Host phase 1 of the v1.2 host-crash/restore e2e. Starts a password-protected
## match with one bot and one real client, lets host/AI/client actions
## accumulate, snapshots the raw core view to user://restore_e2e_fingerprint.json
## and then drops the connection and exits WITHOUT leave_session(), so
## user://host_session.json survives exactly like after a crash.
## Run with restore_client.gd, then restore_host_resume.gd.
##   godot --headless --path game --script res://tests/restore_host_crash.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24643
const PASSWORD := "roompass"
const FINGERPRINT_FILE := "user://restore_e2e_fingerprint.json"


func _initialize() -> void:
	call_deferred("_run")


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if predicate.call():
			return true
	return false


func _run() -> void:
	await process_frame
	var net = root.get_node("Net")
	net.ai_step_delay_ms = 30
	net.bot_sheriff_offer_grace_ms = 80
	net.host_reconnect_grace_ms = 20000
	create_timer(70.0).timeout.connect(func() -> void: print("RESTORE_HOST1_TIMEOUT"); quit(1))
	for path in ["user://host_session.json", "user://client_session.json", FINGERPRINT_FILE]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var error: String = net.host_game("RestoreHost", TEST_PORT, PASSWORD)
	if error.is_empty():
		error = net.add_bot(2)
	if not error.is_empty():
		print("RESTORE_HOST1_FAILED setup: ", error)
		quit(1)
		return
	print("RESTORE_HOST1_READY port=", TEST_PORT)
	if not await _wait_until(func() -> bool: return net.lobby_players.size() >= 3, 20000):
		print("RESTORE_HOST1_FAILED client did not join")
		quit(1)
		return
	if not await _wait_until(func() -> bool: return net.all_humans_ready(), 20000):
		print("RESTORE_HOST1_FAILED client did not ready up")
		quit(1)
		return
	error = net.start_game()
	if not error.is_empty():
		print("RESTORE_HOST1_FAILED start: ", error)
		quit(1)
		return
	print("RESTORE_HOST1_STARTED phase=", net.local_view.get("phase", ""), " round=", net.local_view.get("round", 0))
	var deadline := Time.get_ticks_msec() + 30000
	var reached := false
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if net.local_view.is_empty():
			continue
		if int(net.local_view.get("round", 0)) >= 2 and (net.local_view.get("log", []) as Array).size() >= 30:
			reached = true
			break
		var action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
	if not reached:
		print("RESTORE_HOST1_FAILED snapshot point not reached round=", net.local_view.get("round", 0), " log=", (net.local_view.get("log", []) as Array).size())
		quit(1)
		return
	# Snapshot synchronously: no awaits between reading the view and writing the
	# fingerprint, so the on-disk host save matches this exact state.
	var raw_view: String = str(net._match_core.get_view(0))
	var fingerprint := {
		"round": int(net.local_view.get("round", 0)),
		"phase": str(net.local_view.get("phase", "")),
		"log_count": (net.local_view.get("log", []) as Array).size(),
		"action_count": net._action_log.size(),
		"seed": int(net._match_seed),
		"starting_sheriff": int(net._match_starting_sheriff),
		"view": net._parse_json(raw_view),
	}
	var file := FileAccess.open(FINGERPRINT_FILE, FileAccess.WRITE)
	if file == null:
		print("RESTORE_HOST1_FAILED fingerprint write")
		quit(1)
		return
	file.store_string(JSON.stringify(fingerprint))
	file.close()
	print("RESTORE_HOST1_SNAPSHOT round=", fingerprint["round"], " phase=", fingerprint["phase"], " log=", fingerprint["log_count"],
		" actions=", fingerprint["action_count"], " seed=", fingerprint["seed"], " sheriff=", fingerprint["starting_sheriff"])
	# Freeze the match before dropping the peer so no AI/timeout action can be
	# applied between the snapshot and the process exit (the pause flag itself
	# is not persisted; the restored host pauses again because the human seat
	# starts out disconnected).
	net.set_host_paused(true)
	# Simulate the crash: drop the ENet peer so the client notices the loss and
	# begins its auto reconnect loop, then exit without leave_session/discard.
	var peer = net.multiplayer.multiplayer_peer
	if peer != null:
		peer.close()
	await create_timer(0.3).timeout
	quit(0)
