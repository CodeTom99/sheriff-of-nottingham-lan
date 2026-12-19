extends Node
## In-game LAN voice chat. Voice is sent as 16 kHz mono 16-bit PCM over ENet's
## unreliable RPC transport, relayed by the host. LAN bandwidth is plentiful;
## the design keeps the voice path simple and dependency-free.
##
## v1.2 adds input/output device selection, per-player listening volumes and a
## smoothed microphone level meter. Options persist in user://voice_options.cfg.

signal voice_state_changed

const VOICE_RATE := 16000
const BYTES_PER_SECOND := 32000
const CHUNK_BYTES := 640 # 20 ms at 16 kHz mono 16-bit
const TARGET_PREBUFFER_FRAMES := 960 # 60 ms
const CUTOFF_LIMIT_BYTES := 2600 # drop stale backlog if the peer stalls
const OPTIONS_PATH := "user://voice_options.cfg"
const DEFAULT_DEVICE := "Default" # AudioServer's system-default device entry
const DEFAULT_PLAYER_VOLUME := 100
const MUTE_VOLUME_DB := -80.0
const MIC_LEVEL_ATTACK := 0.65
const MIC_LEVEL_DECAY_PER_SECOND := 1.8
const MIC_LEVEL_HOLD_MS := 150
const MIC_LEVEL_GAIN := 1.6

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

var _input_device := DEFAULT_DEVICE
var _output_device := DEFAULT_DEVICE
var _player_volumes: Dictionary = {}
var _mic_test := false
var _mic_level := 0.0
var _mic_level_target := 0.0
var _mic_level_seen_ms := 0


func _ready() -> void:
	if not InputMap.has_action("voice_ptt"):
		InputMap.add_action("voice_ptt")
		var key := InputEventKey.new()
		key.physical_keycode = KEY_V
		InputMap.action_add_event("voice_ptt", key)
	_load_options()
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


# ---------------------------------------------------------------------------
# Voice settings (v1.2): devices, per-player volume, microphone level
# ---------------------------------------------------------------------------

func get_input_devices() -> PackedStringArray:
	var devices := AudioServer.get_input_device_list()
	if devices.is_empty():
		devices.append(DEFAULT_DEVICE)
	return devices


func get_output_devices() -> PackedStringArray:
	var devices := AudioServer.get_output_device_list()
	if devices.is_empty():
		devices.append(DEFAULT_DEVICE)
	return devices


func get_input_device() -> String:
	return _input_device


func get_output_device() -> String:
	return _output_device


## Switches the microphone device. Returns false for an unknown device.
## An empty name selects the system default. Switching while PTT is held
## releases PTT first and rebuilds the capture path against the new device.
func set_input_device(device_name: String) -> bool:
	var devices := get_input_devices()
	var target := _resolve_device_choice(device_name, devices)
	if target.is_empty():
		return false
	if target == _input_device:
		return true
	if _ptt_down:
		set_ptt(false)
	_input_device = target
	AudioServer.input_device = _input_device
	_save_options()
	if _active:
		_rebuild_capture()
	emit_signal("voice_state_changed")
	return true


## Switches the playback device. Returns false for an unknown device.
func set_output_device(device_name: String) -> bool:
	var devices := get_output_devices()
	var target := _resolve_device_choice(device_name, devices)
	if target.is_empty():
		return false
	if target == _output_device:
		return true
	_output_device = target
	AudioServer.output_device = _output_device
	_save_options()
	emit_signal("voice_state_changed")
	return true


## Per-seat listening volume, 0..100. 0 is mute, 100 is unchanged (0 dB).
## Values persist and are applied to existing and future playback players.
func get_player_volume(index: int) -> int:
	if index < 0:
		return DEFAULT_PLAYER_VOLUME
	return clampi(int(_player_volumes.get(index, DEFAULT_PLAYER_VOLUME)), 0, 100)


func set_player_volume(index: int, percent: int) -> void:
	if index < 0:
		return
	var value := clampi(percent, 0, 100)
	if value == DEFAULT_PLAYER_VOLUME:
		_player_volumes.erase(index)
	else:
		_player_volumes[index] = value
	_apply_player_volume(index)
	_save_options()


## Converts a 0..100 listening volume into the AudioStreamPlayer volume_db value.
static func volume_percent_to_db(percent: int) -> float:
	var value := clampi(percent, 0, 100)
	if value <= 0:
		return MUTE_VOLUME_DB
	return maxf(linear_to_db(float(value) / 100.0), MUTE_VOLUME_DB)


## Raw capture frames (stereo, mix rate) -> 0..1 meter target. Uses a blend of
## peak and RMS so both quiet speech and loud pops are visible, with gain.
static func level_from_frames(frames: PackedVector2Array) -> float:
	if frames.is_empty():
		return 0.0
	var sum_sq := 0.0
	var peak := 0.0
	for frame: Vector2 in frames:
		var mono := absf((frame.x + frame.y) * 0.5)
		peak = maxf(peak, mono)
		sum_sq += mono * mono
	var rms := sqrt(sum_sq / float(frames.size()))
	return clampf(maxf(peak, rms * 2.0) * MIC_LEVEL_GAIN, 0.0, 1.0)


## One smoothing step for the level meter: quick attack, gentle linear decay.
static func step_mic_level(current: float, target: float, delta: float) -> float:
	var clamped_current := clampf(current, 0.0, 1.0)
	var clamped_target := clampf(target, 0.0, 1.0)
	if clamped_target > clamped_current:
		return clampf(lerpf(clamped_current, clamped_target, MIC_LEVEL_ATTACK), 0.0, 1.0)
	return clampf(move_toward(
		clamped_current, clamped_target, MIC_LEVEL_DECAY_PER_SECOND * maxf(delta, 0.0)), 0.0, 1.0)


## Smoothed microphone level, 0..1. Live while PTT (or the mic test) is active
## and slowly falls back to 0 afterwards.
func get_mic_level() -> float:
	return clampf(_mic_level, 0.0, 1.0)


func is_mic_testing() -> bool:
	return _mic_test


## Dedicated microphone self-test: captures and meters the mic without sending
## voice packets. Used by the settings overlay's "hold to test" button.
func set_mic_test(active: bool) -> void:
	if not _active:
		_mic_test = false
		return
	if _mic_test == active:
		return
	_mic_test = active
	if active:
		if not _ptt_down:
			_begin_capture()
		_mic_level_seen_ms = 0
	else:
		_mic_level_target = 0.0


## Restores every per-player volume to 100 (devices and other flags untouched).
func reset_player_volumes() -> void:
	_player_volumes.clear()
	for index in _playback_players.keys():
		_apply_player_volume(int(index))
	_save_options()


## "Restore defaults" for voice settings: system-default input/output devices
## and 100% for every player. "Mute self" / "deafen" session toggles are kept.
func reset_voice_options() -> void:
	var default_input := _default_device(get_input_devices())
	var default_output := _default_device(get_output_devices())
	var input_changed := _input_device != default_input
	if _ptt_down:
		set_ptt(false)
	_input_device = default_input
	_output_device = default_output
	_player_volumes.clear()
	_apply_audio_devices()
	for index in _playback_players.keys():
		_apply_player_volume(int(index))
	if _active and input_changed:
		_rebuild_capture()
	_save_options()
	emit_signal("voice_state_changed")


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
	_mic_test = false
	_mic_level = 0.0
	_mic_level_target = 0.0
	_mic_level_seen_ms = 0
	_apply_audio_devices()
	if _audio_available():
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
	_mic_test = false
	_mic_level = 0.0
	_mic_level_target = 0.0
	_mic_level_seen_ms = 0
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
	_setup_capture()
	for index in range(Net.lobby_players.size()):
		if index == Net.my_index or Net.is_bot_player(index):
			continue
		_create_playback_player(index)


func _ensure_capture_bus() -> void:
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

	_capture_rate = int(AudioServer.get_mix_rate())
	if _capture_rate <= 0:
		_capture_rate = 44100


func _start_mic_player() -> void:
	_mic_player = AudioStreamPlayer.new()
	_mic_player.name = "MicrophoneCapture"
	_mic_player.stream = AudioStreamMicrophone.new()
	_mic_player.bus = "VoiceCapture"
	add_child(_mic_player)
	_mic_player.play()


func _setup_capture() -> void:
	_ensure_capture_bus()
	_start_mic_player()


## Stops the old microphone stream and opens capture again (used after an input
## device switch). Safe without a window/audio device: only buffers are reset.
func _rebuild_capture() -> void:
	if _mic_player != null:
		_mic_player.stop()
		_mic_player.queue_free()
		_mic_player = null
	_capture_effect = null
	if _audio_available():
		_setup_capture()
	_begin_capture()


func _create_playback_player(index: int) -> void:
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = float(VOICE_RATE)
	generator.buffer_length = 0.35
	var player := AudioStreamPlayer.new()
	player.name = "VoiceSpeaker%d" % index
	player.stream = generator
	player.bus = "Master"
	player.volume_db = volume_percent_to_db(get_player_volume(index))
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
	_mic_level_target = 0.0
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
	_update_mic_level(delta)


func _pump_capture() -> void:
	if _capture_effect == null:
		return
	var available := _capture_effect.get_frames_available()
	if available <= 0:
		return
	var frames := _capture_effect.get_buffer(available)
	var sending := is_transmitting()
	var metering := sending or _ptt_down or _mic_test
	if metering and not frames.is_empty():
		_mic_level_target = level_from_frames(frames)
		_mic_level_seen_ms = Time.get_ticks_msec()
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


# ---------------------------------------------------------------------------
# Voice settings internals
# ---------------------------------------------------------------------------

func _update_mic_level(delta: float) -> void:
	var target := 0.0
	if (_ptt_down or _mic_test) and Time.get_ticks_msec() - _mic_level_seen_ms <= MIC_LEVEL_HOLD_MS:
		target = _mic_level_target
	_mic_level = step_mic_level(_mic_level, target, delta)


func _apply_player_volume(index: int) -> void:
	var player: AudioStreamPlayer = _playback_players.get(index)
	if player == null or not is_instance_valid(player):
		return
	player.volume_db = volume_percent_to_db(get_player_volume(index))


func _apply_audio_devices() -> void:
	AudioServer.input_device = _input_device
	AudioServer.output_device = _output_device


## Headless CI runs the Dummy audio driver: skip capture/playback setup there.
## A real driver (WASAPI) is set up even when the display is headless, which
## also lets the WASAPI capture path be exercised without opening a window.
func _audio_available() -> bool:
	return AudioServer.get_driver_name() != "Dummy"


func _default_device(devices: PackedStringArray) -> String:
	if devices.is_empty() or devices.has(DEFAULT_DEVICE):
		return DEFAULT_DEVICE
	return devices[0]


func _resolve_device_choice(device_name: String, devices: PackedStringArray) -> String:
	if device_name.is_empty():
		return _default_device(devices)
	if devices.has(device_name):
		return device_name
	return ""


func _load_options() -> void:
	_player_volumes.clear()
	_input_device = _default_device(get_input_devices())
	_output_device = _default_device(get_output_devices())
	var config := ConfigFile.new()
	if config.load(OPTIONS_PATH) != OK:
		return
	var saved_input := str(config.get_value("devices", "input", ""))
	if get_input_devices().has(saved_input):
		_input_device = saved_input
	var saved_output := str(config.get_value("devices", "output", ""))
	if get_output_devices().has(saved_output):
		_output_device = saved_output
	var saved_volumes: Variant = config.get_value("volumes", "players", {})
	if saved_volumes is Dictionary:
		var volumes: Dictionary = saved_volumes
		for raw_key in volumes.keys():
			var key_text := str(raw_key)
			if not key_text.is_valid_int():
				continue
			var index := int(key_text)
			if index < 0:
				continue
			var raw_value: Variant = volumes[raw_key]
			if raw_value is int or raw_value is float:
				_player_volumes[index] = clampi(int(raw_value), 0, 100)


func _save_options() -> void:
	var config := ConfigFile.new()
	config.set_value("devices", "input", _input_device)
	config.set_value("devices", "output", _output_device)
	var volumes: Dictionary = {}
	for raw_index in _player_volumes.keys():
		volumes[str(int(raw_index))] = int(_player_volumes[raw_index])
	config.set_value("volumes", "players", volumes)
	config.save(OPTIONS_PATH)
