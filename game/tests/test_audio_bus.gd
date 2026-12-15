extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var bus_index := AudioServer.get_bus_index("TestCapture")
	if bus_index < 0:
		AudioServer.add_bus()
		bus_index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus_index, "TestCapture")
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 0.3
	AudioServer.add_bus_effect(bus_index, capture)
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = 44100.0
	generator.buffer_length = 0.2
	var player := AudioStreamPlayer.new()
	player.stream = generator
	player.bus = "TestCapture"
	root.add_child(player)
	player.play()
	var playback := player.get_stream_playback() as AudioStreamGeneratorPlayback
	print("driver=", AudioServer.get_driver_name(), " mix_rate=", AudioServer.get_mix_rate())
	for mode in ["normal", "volume_-80", "muted"]:
		AudioServer.set_bus_mute(bus_index, false)
		AudioServer.set_bus_volume_db(bus_index, 0.0)
		if mode == "volume_-80":
			AudioServer.set_bus_volume_db(bus_index, -80.0)
		elif mode == "muted":
			AudioServer.set_bus_mute(bus_index, true)
		capture.clear_buffer()
		if playback == null:
			playback = player.get_stream_playback() as AudioStreamGeneratorPlayback
		for frame in range(40):
			await process_frame
			if playback != null:
				var room := playback.get_frames_available()
				for i in range(mini(room, 600)):
					playback.push_frame(Vector2(0.25, 0.25))
		var available := capture.get_frames_available()
		var buffer := capture.get_buffer(available)
		print(mode, " captured_frames=", available, " buffer_size=", buffer.size())
	AudioServer.set_bus_mute(bus_index, false)
	AudioServer.set_bus_volume_db(bus_index, 0.0)
	quit(0)
