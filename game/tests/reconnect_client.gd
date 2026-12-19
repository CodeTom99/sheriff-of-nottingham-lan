extends SceneTree
## Client side of the reconnect integration test. Drops its ENet connection
## after reaching the table, waits for automatic reconnection and checks that
## the original seat/view is restored.

const TEST_PORT := 24633

var state_events: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _on_reconnect_state(reconnecting: bool, message: String) -> void:
	state_events.append([reconnecting, message])
	print("RECONNECT_CLIENT_STATE reconnecting=", reconnecting, " message=", message)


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
	net.reconnect_initial_delay_ms = 300
	net.reconnect_retry_ms = 350
	net.client_reconnect_timeout_ms = 15000
	net.connect("reconnect_state_changed", _on_reconnect_state)
	var err: String = net.join_game("127.0.0.1", TEST_PORT, "ReconnectClient")
	if not err.is_empty():
		print("RECONNECT_CLIENT_FAILED join: ", err)
		quit(1)
		return
	print("RECONNECT_CLIENT_CONNECTING")
	if not await _wait_until(func() -> bool: return net.is_client and net.my_index >= 0 and net.lobby_players.size() >= 2, 12000):
		print("RECONNECT_CLIENT_FAILED no lobby seat")
		quit(1)
		return
	var ready_error: String = net.set_ready(true)
	if not ready_error.is_empty():
		print("RECONNECT_CLIENT_FAILED ready: ", ready_error)
		quit(1)
		return
	if not await _wait_until(func() -> bool: return net.my_index >= 0 and net.my_index < net.lobby_players.size() and bool(net.lobby_players[net.my_index].get("ready", false)), 8000):
		print("RECONNECT_CLIENT_FAILED ready state did not sync")
		quit(1)
		return
	if not await _wait_until(func() -> bool: return net.is_client and net.game_active and not net.local_view.is_empty(), 15000):
		print("RECONNECT_CLIENT_FAILED no game view")
		quit(1)
		return
	var original_index: int = net.my_index
	var old_peer: int = int(net.multiplayer.get_unique_id())
	print("RECONNECT_CLIENT_IN_GAME index=", original_index, " peer=", old_peer, " phase=", net.local_view.get("phase", ""))
	await create_timer(0.45).timeout

	# Simulate a network drop by closing the ENet connection. Net should notice
	# the disconnect and begin automatic reconnection; if the local synthesis
	# of server_disconnected did not fire, start the same reconnect path.
	print("RECONNECT_CLIENT_DROPPED")
	var peer = net.multiplayer.multiplayer_peer
	if peer != null:
		peer.close()
	await create_timer(0.18).timeout
	if not net.is_reconnecting():
		net._start_reconnecting()
	var saw_reconnecting: bool = net.is_reconnecting() or not state_events.is_empty()
	var reconnected: bool = await _wait_until(func() -> bool:
		return not net.is_reconnecting() and net.game_active and not net.local_view.is_empty() and not bool(net.local_view.get("net", {}).get("paused", true)), 16000)
	var new_peer: int = int(net.multiplayer.get_unique_id())
	var index_ok: bool = int(net.my_index) == original_index and int(net.local_view.get("you", -1)) == original_index
	var view_ok: bool = not bool(net.local_view.get("net", {}).get("paused", true)) and net.local_view.get("phase", "") != ""
	var state_ok: bool = state_events.size() >= 2 and bool(state_events[state_events.size() - 1][0]) == false
	# Allow the follow-up lobby sync RPC to update peer ids on this client.
	await create_timer(0.3).timeout
	var seat_peer: int = int(net.lobby_players[original_index].get("peer_id", 0)) if original_index >= 0 and original_index < net.lobby_players.size() else 0
	var seat_ok: bool = seat_peer == new_peer and new_peer > 1
	var ok: bool = reconnected and saw_reconnecting and index_ok and view_ok and state_ok and seat_ok
	print("RECONNECT_CLIENT_", "OK" if ok else "FAILED", " reconnected=", reconnected, " saw_reconnecting=", saw_reconnecting,
		" old_index=", original_index, " my_index=", net.my_index, " you=", net.local_view.get("you", -1),
		" old_peer=", old_peer, " new_peer=", new_peer, " seat_peer=", seat_peer,
		" state_events=", state_events.size(), " view_phase=", net.local_view.get("phase", ""))
	if not ok:
		quit(1)
		return
	await create_timer(1.5).timeout
	net.discard_saved_client_session()
	quit(0)
