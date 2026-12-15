extends SceneTree
## Headless voice relay test client. Run with:
##   godot --headless --path game --script res://tests/voice_net_client.gd -- A
## Client A sends synthetic voice packets; client B only listens (including
## the packet relayed by the host from A).

const TEST_PORT := 24603


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var my_name := "VoiceClient"
	if args.size() > 0:
		my_name = str(args[0])
	var net = root.get_node("Net")
	var voice = root.get_node("Voice")
	var error: String = net.join_game("127.0.0.1", TEST_PORT, my_name)
	if error != "":
		print("VOICE_CLIENT_ERROR ", error)
		quit(1)
		return
	var deadline := Time.get_ticks_msec() + 20000
	while (not net.is_client or net.lobby_players.size() < 3) and Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
	if not net.is_client or net.lobby_players.size() < 3:
		print("VOICE_CLIENT_ERROR lobby not ready")
		quit(1)
		return
	await create_timer(0.5).timeout
	voice.start_voice()
	for index in range(3):
		if index != net.my_index:
			voice._create_playback_player(index)
	var other_index := -1
	for index in range(net.lobby_players.size()):
		if index != 0 and index != net.my_index:
			other_index = index
			break
	var packet := PackedByteArray()
	packet.resize(640)
	packet.fill(0x22 if my_name == "A" else 0x33)
	if my_name == "A":
		await create_timer(0.8).timeout
		for sequence in range(5):
			voice._send_voice_chunk(packet)
			await create_timer(0.03).timeout
		await create_timer(2.2).timeout
	else:
		await create_timer(1.5).timeout
		for sequence in range(5):
			voice._send_voice_chunk(packet)
			await create_timer(0.03).timeout
		await create_timer(1.5).timeout
	var from_host: int = int(voice._recv_next_seq.get(0, -1))
	var from_other: int = int(voice._recv_next_seq.get(other_index, -1))
	if my_name == "A":
		print("VOICE_CLIENT_A_RECEIVED from_host=", from_host, " from_B=", from_other)
		print("VOICE_CLIENT_A_OK=", from_host >= 5 and from_other >= 5)
		quit(0 if from_host >= 5 and from_other >= 5 else 1)
	else:
		print("VOICE_CLIENT_B_RECEIVED from_host=", from_host, " from_A=", from_other)
		print("VOICE_CLIENT_B_OK=", from_host >= 5 and from_other >= 5)
		quit(0 if from_host >= 5 and from_other >= 5 else 1)
