extends SceneTree
## Host side of the reconnect integration test. Run with reconnect_client.gd.

const TEST_PORT := 24633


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
	net.ai_step_delay_ms = 80
	net.bot_sheriff_offer_grace_ms = 200
	var err: String = net.host_game("ReconnectHost", TEST_PORT)
	if err.is_empty():
		err = net.add_bot(1)
	if not err.is_empty():
		print("RECONNECT_HOST_FAILED setup: ", err)
		quit(1)
		return
	print("RECONNECT_HOST_READY port=", TEST_PORT)
	if not await _wait_until(func() -> bool: return net.lobby_players.size() >= 3, 15000):
		print("RECONNECT_HOST_FAILED no client joined")
		quit(1)
		return
	var client_index := -1
	for index in range(1, net.lobby_players.size()):
		if not net.is_bot_player(index):
			client_index = index
	if client_index < 0:
		print("RECONNECT_HOST_FAILED no client seat")
		quit(1)
		return
	var old_peer: int = int(net.peer_id_for_player(client_index))
	var client_name := str(net.lobby_players[client_index].get("name", ""))
	print("RECONNECT_HOST_LOBBY client_index=", client_index, " old_peer=", old_peer, " name=", client_name)
	if not await _wait_until(func() -> bool: return net.all_humans_ready(), 10000):
		print("RECONNECT_HOST_FAILED client did not ready up")
		quit(1)
		return
	err = net.start_game()
	if not err.is_empty():
		print("RECONNECT_HOST_FAILED start: ", err)
		quit(1)
		return
	if not await _wait_until(func() -> bool: return not net.local_view.is_empty(), 5000):
		print("RECONNECT_HOST_FAILED no view")
		quit(1)
		return
	print("RECONNECT_HOST_STARTED phase=", net.local_view.get("phase", ""))
	var saw_pause: bool = await _wait_until(func() -> bool: return net.is_game_paused() and bool(net.local_view.get("net", {}).get("paused", false)), 10000)
	var pause_reason := str(net.local_view.get("net", {}).get("pause_reason", ""))
	if saw_pause:
		print("RECONNECT_HOST_PAUSED reason=", pause_reason)
	var resumed: bool = await _wait_until(func() -> bool: return not net.is_game_paused() and not bool(net.local_view.get("net", {}).get("paused", true)), 12000)
	var new_peer: int = int(net.peer_id_for_player(client_index))
	var still_named: bool = client_index < net.lobby_players.size() and str(net.lobby_players[client_index].get("name", "")) == client_name
	var old_peer_gone: bool = net._index_for_peer(old_peer) < 0
	var start_ok: bool = saw_pause and resumed
	var peer_ok: bool = new_peer > 1 and (new_peer == old_peer or old_peer_gone)
	var ok: bool = start_ok and peer_ok and still_named and net._disconnected_indices.is_empty()
	print("RECONNECT_HOST_", "OK" if ok else "FAILED", " saw_pause=", saw_pause, " reason=", pause_reason, " resumed=", resumed,
		" old_peer=", old_peer, " new_peer=", new_peer, " still_named=", still_named, " old_peer_gone=", old_peer_gone,
		" disconnected=", net._disconnected_indices, " phase=", net.local_view.get("phase", ""))
	if not ok:
		net.leave_session()
		await create_timer(0.4).timeout
		quit(1)
		return
	# Stay connected briefly so the client can confirm its restored view.
	await create_timer(1.0).timeout
	net.discard_saved_host_session()
	net.leave_session()
	await create_timer(0.4).timeout
	quit(0)
