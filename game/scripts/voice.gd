extends Node
## In-game LAN voice chat. Voice is sent as 16 kHz mono 16-bit PCM over ENet's
## unreliable RPC transport, relayed by the host. LAN bandwidth is plentiful;
## the design keeps the voice path simple and dependency-free.

signal voice_state_changed

const VOICE_RATE := 16000
const BYTES_PER_SECOND := 32000
const CHUNK_BYTES := 640 # 20 ms at 16 kHz mono 16-bit
const TARGET_PREBUFFER_FRAMES := 960 # 60 ms
const CUTOFF_LIMIT_BYTES := 2600 # drop stale backlog if the peer stalls

var _active := false
var _ptt_down := false
var _mic_muted := false
var _deafened := false

var _capture_effect: AudioEffectCapture
var _mic_player: AudioStreamPlayer
var _capture_rate := 44100
var _resample_phase := 0
var _resample_sum := 0.0
var _resample_count := 0
var _pending_bytes := PackedByteArray()
var _was_sending := false
var _send_seq := 0

var _playback_players: Dictionary = {}
var _playback_queues: Dictionary = {}
var _playback_primed: Dictionary = {}
var _playback_first_ms: Dictionary = {}
var _playback_last_packet_ms: Dictionary = {}
var _recv_next_seq: Dictionary = {}


func _ready() -> void:
	if not InputMap.has_action("voice_ptt"):
		InputMap.add_action("voice_ptt")
		var key := InputEventKey.new()
		key.physical_keycode = KEY_V
		InputMap.action_add_event("voice_ptt", key)
	set_process(false)


func is_active() -> bool:
	return _active


func is_ptt_down() -> bool:
	return _ptt_down


func is_mic_muted() -> bool:
	return _mic_muted


func is_deafened() -> bool:
	return _deafened


func is_transmitting() -> bool:
	return _active and _ptt_down and not _mic_muted


func start_voice() -> void:
	if _active:
		return
	if not Net.is_host and not Net.is_client:
		return
	_active = true
	_ptt_down = false
	_was_sending = false
	_deafened = false
	_pending_bytes = PackedByteArray()
	_resample_phase = 0
	_resample_sum = 0.0
	_resample_count = 0
	_send_seq = 0
	if DisplayServer.get_name() != "headless":
		_setup_audio()
	set_process(true)
	emit_signal("voice_state_changed")


func stop_voice() -> void:
	if not _active and _playback_players.is_empty() and _mic_player == null:
		return
	_active = false
	_ptt_down = false
	_was_sending = false
	_pending_bytes = PackedByteArray()
	if _mic_player != null:
		_mic_player.stop()
		_mic_player.queue_free()
		_mic_player = null
	for player in _playback_players.values():
		if is_instance_valid(player):
			player.stop()
			player.queue_free()
	_playback_players.clear()
	_playback_queues.clear()
	_playback_primed.clear()
	_playback_first_ms.clear()
	_playback_last_packet_ms.clear()
	_recv_next_seq.clear()
	_capture_effect = null
	set_process(false)
	emit_signal("voice_state_changed")


func set_ptt(pressed: bool) -> void:
	if not _active:
		return
	if _ptt_down == pressed:
		return
	if pressed:
		_ptt_down = true
		_begin_capture()
	else:
		_flush_pending_voice()
		_ptt_down = false
		_was_sending = false
	emit_signal("voice_state_changed")


func release_ptt() -> void:
	if _ptt_down:
		set_ptt(false)


func set_mic_muted(muted: bool) -> void:
	if _mic_muted == muted:
		return
	if muted and _ptt_down:
		_flush_pending_voice()
	_mic_muted = muted
	if muted:
		_pending_bytes = PackedByteArray()
		_was_sending = false
	emit_signal("voice_state_changed")


func set_deafened(deafened: bool) -> void:
	if _deafened == deafened:
		return
	_deafened = deafened
	if deafened:
		for index in _playback_queues.keys():
			_playback_queues[index] = PackedVector2Array()
		_playback_primed.clear()
		_playback_last_packet_ms.clear()
		for index in _recv_next_seq.keys():
			_recv_next_seq[index] = -1
	emit_signal("voice_state_changed")


func _setup_audio() -> void:
	var bus_index := AudioServer.get_bus_index("VoiceCapture")
	if bus_index < 0:
		AudioServer.add_bus()
		bus_index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus_index, "VoiceCapture")
	var effect: AudioEffectCapture = null
	for index in range(AudioServer.get_bus_effect_count(bus_index)):
		var current := AudioServer.get_bus_effect(bus_index, index)
		if current is AudioEffectCapture:
			effect = current
			break
	if effect == null:
		effect = AudioEffectCapture.new()
		effect.buffer_length = 0.25
		AudioServer.add_bus_effect(bus_index, effect)
	_capture_effect = effect
	# Keep the capture bus inaudible on the speakers while still feeding effects.
	AudioServer.set_bus_volume_db(bus_index, -80.0)

	_mic_player = AudioStreamPlayer.new()
	_mic_player.name = "MicrophoneCapture"
	_mic_player.stream = AudioStreamMicrophone.new()
	_mic_player.bus = "VoiceCapture"
	add_child(_mic_player)
	_mic_player.play()

	_capture_rate = int(AudioServer.get_mix_rate())
	if _capture_rate <= 0:
		_capture_rate = 44100
	for index in range(Net.lobby_players.size()):
		if index == Net.my_index or Net.is_bot_player(index):
			continue
		_create_playback_player(index)


func _create_playback_player(index: int) -> void:
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = float(VOICE_RATE)
	generator.buffer_length = 0.35
	var player := AudioStreamPlayer.new()
	player.name = "VoiceSpeaker%d" % index
	player.stream = generator
	player.bus = "Master"
	add_child(player)
	player.play()
	_playback_players[index] = player
	_playback_queues[index] = PackedVector2Array()
	_playback_primed[index] = false
	_playback_first_ms[index] = 0
	_playback_last_packet_ms[index] = 0
	_recv_next_seq[index] = -1


func _begin_capture() -> void:
	_pending_bytes = PackedByteArray()
	_resample_phase = 0
	_resample_sum = 0.0
	_resample_count = 0
	_was_sending = false
	if _capture_effect != null:
		_capture_effect.clear_buffer()


func _flush_pending_voice() -> void:
	if _pending_bytes.size() > 0:
		_send_voice_chunk(_pending_bytes)
		_pending_bytes = PackedByteArray()
	_was_sending = false
	_resample_phase = 0
	_resample_sum = 0.0
	_resample_count = 0


func _send_voice_chunk(chunk: PackedByteArray) -> void:
	if not _active or chunk.is_empty():
		return
	var seq := _send_seq
	_send_seq += 1
	if Net.is_host:
		if Net.lobby_players.size() > 1:
			_client_voice_packet.rpc(Net.my_index, seq, chunk)
	else:
		_voice_to_server.rpc_id(1, seq, chunk)


@rpc("any_peer", "call_remote", "unreliable")
func _voice_to_server(seq: int, data: PackedByteArray) -> void:
	if not _active or not Net.is_host:
		return
	var sender := multiplayer.get_remote_sender_id()
	var speaker := Net.player_index_for_peer(sender)
	if speaker <= 0:
		return
	_handle_voice_packet(speaker, seq, data)
	for index in range(1, Net.lobby_players.size()):
		if index == speaker:
			continue
		var peer_id := Net.peer_id_for_player(index)
		if peer_id > 1:
			_client_voice_packet.rpc_id(peer_id, speaker, seq, data)


@rpc("authority", "call_remote", "unreliable")
func _client_voice_packet(speaker_index: int, seq: int, data: PackedByteArray) -> void:
	if not _active or Net.is_host:
		return
	_handle_voice_packet(speaker_index, seq, data)


func _handle_voice_packet(speaker_index: int, seq: int, data: PackedByteArray) -> void:
	if _deafened or speaker_index == Net.my_index:
		return
	if not _playback_players.has(speaker_index):
		return
	var expected := int(_recv_next_seq.get(speaker_index, -1))
	if expected >= 0 and seq < expected:
		return
	if seq > expected and expected >= 0:
		# A packet was lost. Jump ahead rather than stalling the speaker.
		pass
	_recv_next_seq[speaker_index] = seq + 1
	if data.size() < 2:
		return
	var queue: PackedVector2Array = _playback_queues.get(speaker_index, PackedVector2Array())
	var was_empty := queue.is_empty()
	var now_ms := Time.get_ticks_msec()
	var sample_count := data.size() / 2
	var base := queue.size()
	queue.resize(base + sample_count)
	for sample_index in range(sample_count):
		var value := float(data.decode_s16(sample_index * 2)) / 32768.0
		queue[base + sample_index] = Vector2(value, value)
	if queue.size() > CUTOFF_LIMIT_BYTES:
		queue = queue.slice(queue.size() - CUTOFF_LIMIT_BYTES)
	_playback_queues[speaker_index] = queue
	var last_packet := int(_playback_last_packet_ms.get(speaker_index, 0))
	if was_empty and (last_packet == 0 or now_ms - last_packet > 200):
		_playback_primed[speaker_index] = false
		_playback_first_ms[speaker_index] = now_ms
	_playback_last_packet_ms[speaker_index] = now_ms


func _process(delta: float) -> void:
	if not _active:
		return
	_pump_capture()
	_pump_playback()


func _pump_capture() -> void:
	if _capture_effect == null:
		return
	var available := _capture_effect.get_frames_available()
	if available <= 0:
		return
	var frames := _capture_effect.get_buffer(available)
	var sending := is_transmitting()
	if sending and not _was_sending:
		_resample_phase = 0
		_resample_sum = 0.0
		_resample_count = 0
		_pending_bytes = PackedByteArray()
	_was_sending = sending
	if not sending:
		_pending_bytes = PackedByteArray()
		return
	var out := PackedByteArray()
	for frame in frames:
		var mono := (frame.x + frame.y) * 0.5
		_resample_sum += mono
		_resample_count += 1
		_resample_phase += VOICE_RATE
		if _resample_phase >= _capture_rate:
			_resample_phase -= _capture_rate
			var sample_value := _resample_sum / float(maxi(_resample_count, 1))
			_resample_sum = 0.0
			_resample_count = 0
			var int_sample := int(round(clampf(sample_value, -1.0, 1.0) * 32767.0))
			var offset := out.size()
			out.resize(offset + 2)
			out.encode_s16(offset, int_sample)
	if not out.is_empty():
		_pending_bytes.append_array(out)
	while _pending_bytes.size() >= CHUNK_BYTES:
		var chunk := _pending_bytes.slice(0, CHUNK_BYTES)
		_pending_bytes = _pending_bytes.slice(CHUNK_BYTES)
		_send_voice_chunk(chunk)


func _pump_playback() -> void:
	if _deafened:
		return
	for index in _playback_players.keys():
		var queue: PackedVector2Array = _playback_queues.get(index, PackedVector2Array())
		if queue.is_empty():
			continue
		if not bool(_playback_primed.get(index, false)):
			var elapsed := Time.get_ticks_msec() - int(_playback_first_ms.get(index, 0))
			if queue.size() < TARGET_PREBUFFER_FRAMES and elapsed < 90:
				continue
			_playback_primed[index] = true
		var player: AudioStreamPlayer = _playback_players[index]
		if not is_instance_valid(player):
			continue
		var playback := player.get_stream_playback() as AudioStreamGeneratorPlayback
		if playback == null:
			continue
		var available := playback.get_frames_available()
		if available <= 0:
			continue
		var to_push := mini(queue.size(), available)
		for frame_index in range(to_push):
			playback.push_frame(queue[frame_index])
		if to_push >= queue.size():
			queue = PackedVector2Array()
		else:
			queue = queue.slice(to_push)
		_playback_queues[index] = queue
