extends SceneTree
## Headless voice relay test host. Run with:
##   godot --headless --path game --script res://tests/voice_net_host.gd

const TEST_PORT := 24603


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var net = root.get_node("Net")
	var voice = root.get_node("Voice")
	var error: String = net.host_game("VoiceHost", TEST_PORT)
	if error != "":
		print("VOICE_HOST_ERROR ", error)
		quit(1)
		return
	var deadline := Time.get_ticks_msec() + 20000
	while net.lobby_players.size() < 3 and Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
	if net.lobby_players.size() < 3:
		print("VOICE_HOST_ERROR clients did not join")
		quit(1)
		return
	await create_timer(0.5).timeout
	voice.start_voice()
	for index in range(1, 3):
		voice._create_playback_player(index)
	await create_timer(1.0).timeout
	var packet := PackedByteArray()
	packet.resize(640)
	packet.fill(0x11)
	for sequence in range(5):
		voice._send_voice_chunk(packet)
		await create_timer(0.03).timeout
	await create_timer(2.4).timeout
	var from_a: int = int(voice._recv_next_seq.get(1, -1))
	var from_b: int = int(voice._recv_next_seq.get(2, -1))
	print("VOICE_HOST_RECEIVED from_A=", from_a, " from_B=", from_b)
	print("VOICE_HOST_OK=", from_a >= 5 and from_b >= 5)
	voice.stop_voice()
	quit(0 if from_a >= 5 and from_b >= 5 else 1)
