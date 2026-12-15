extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	print("display=", DisplayServer.get_name(), " audio_driver=", AudioServer.get_driver_name(), " mix_rate=", AudioServer.get_mix_rate())
	var net = root.get_node("Net")
	net.is_host = true
	net.is_client = false
	net.game_active = true
	net.my_index = 0
	net.lobby_players = [
		{"peer_id": 1, "name": "A"},
		{"peer_id": 2, "name": "B"},
		{"peer_id": 3, "name": "C"},
	]
	var voice = root.get_node("Voice")
	voice.start_voice()
	await create_timer(0.6).timeout
	print("active=", voice.is_active(), " capture=", voice._capture_effect != null, " mic=", voice._mic_player != null, " playback=", voice._playback_players.keys(), " rate=", voice._capture_rate)
	voice.set_ptt(true)
	await create_timer(0.7).timeout
	voice.set_ptt(false)
	await create_timer(0.3).timeout
	print("ptt_cycle_done pending_bytes=", voice._pending_bytes.size(), " seq=", voice._send_seq)
	voice.stop_voice()
	await process_frame
	print("DONE")
	quit(0)
