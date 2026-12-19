extends SceneTree
## Headless verification for the v1.2 voice settings work.
## Run:
##   godot --headless --path game --script res://tests/test_voice_settings.gd
##
## Covers: volume dB mapping, per-player volume persistence and live/new-player
## application, device enumeration/set/validation and safe fallback in headless,
## microphone level math + decay, and the settings overlay lifecycle (create,
## device controls, mic test, per-player sliders, reset, Esc/close, on_close).
## The real user://voice_options.cfg is backed up before the run and restored at
## the end so a developer's saved voice settings are never polluted.

const Kit = preload("res://scripts/ui_kit.gd")
const VoiceSettingsOverlay = preload("res://scripts/voice_settings_overlay.gd")
const OPTIONS_PATH := "user://voice_options.cfg"

var _voice
var _net
var _host: Control
var _ok := true
var _checks := 0
var _had_config := false
var _saved_config := PackedByteArray()


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_ok = false
		push_error("VOICE_SETTINGS check failed: " + label)
		print("VOICE_SETTINGS_FAIL ", label)


func _approx(a: float, b: float, tolerance: float = 0.001) -> bool:
	return absf(a - b) <= tolerance


## Creates a fresh playback player for `index`, replacing one that start_voice
## may already have created (windowed / real-audio runs).
func _replace_playback_player(index: int) -> AudioStreamPlayer:
	if _voice._playback_players.has(index):
		var old: AudioStreamPlayer = _voice._playback_players[index]
		if old != null and is_instance_valid(old):
			old.stop()
			old.queue_free()
		_voice._playback_players.erase(index)
	_voice._create_playback_player(index)
	return _voice._playback_players.get(index)


func _backup_config() -> void:
	_had_config = FileAccess.file_exists(OPTIONS_PATH)
	if _had_config:
		_saved_config = FileAccess.get_file_as_bytes(OPTIONS_PATH)


func _restore_config() -> void:
	if _had_config:
		var file := FileAccess.open(OPTIONS_PATH, FileAccess.WRITE)
		if file != null:
			file.store_buffer(_saved_config)
			file.close()
	elif FileAccess.file_exists(OPTIONS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(OPTIONS_PATH))


func _run() -> void:
	await process_frame
	_voice = root.get_node_or_null("Voice")
	_net = root.get_node_or_null("Net")
	_check(_voice != null, "Voice autoload present")
	_check(_net != null, "Net autoload present")
	if _voice == null or _net == null:
		print("VOICE_SETTINGS_FAILED missing autoload")
		quit(1)
		return

	_backup_config()
	_voice.reset_voice_options()
	await process_frame

	_test_volume_math()
	_test_level_math()
	_test_device_api()

	# Host-like lobby: seat 0 is us, 1 and 3 are humans, 2 is a bot.
	_net.is_host = true
	_net.is_client = false
	_net.my_index = 0
	_net.lobby_players = [
		{"peer_id": 1, "name": "房主", "is_bot": false},
		{"peer_id": 2, "name": "Alice", "is_bot": false},
		{"peer_id": 3, "name": "电脑玩家 3", "is_bot": true},
		{"peer_id": 4, "name": "Bob", "is_bot": false},
	]
	_voice.start_voice()
	await process_frame
	_check(_voice.is_active(), "voice starts in headless mode")
	await _test_input_switch_active()

	_test_volume_api()
	await _test_mic_level()
	await _test_overlay()

	# Leaving the table: stop_voice resets the meter and the capture state.
	_voice._mic_level = 0.6
	_voice.stop_voice()
	await process_frame
	await process_frame
	await process_frame
	_check(not _voice.is_active(), "stop_voice deactivates voice")
	_check(_voice.get_mic_level() == 0.0, "stop_voice clears the microphone level")
	_voice.set_mic_test(true)
	_check(not _voice.is_mic_testing(), "mic test is ignored while voice is inactive")
	_voice.reset_voice_options()
	_check(_voice.get_player_volume(1) == 100, "reset_voice_options restores player volume")
	_check(_voice.get_input_device() == "Default" and _voice.get_output_device() == "Default",
		"reset_voice_options restores default devices")

	# Restore whatever the developer had before this test ran.
	_restore_config()
	var restored := true
	if _had_config:
		restored = FileAccess.get_file_as_bytes(OPTIONS_PATH) == _saved_config
	else:
		restored = not FileAccess.file_exists(OPTIONS_PATH)
	_check(restored, "user voice_options.cfg is restored/cleaned after the test")

	print("VOICE_SETTINGS driver=", AudioServer.get_driver_name(), " display=", DisplayServer.get_name(),
		" checks=", _checks, " had_config=", _had_config)
	print("VOICE_SETTINGS_OK" if _ok else "VOICE_SETTINGS_FAILED", " checks=", _checks)
	quit(0 if _ok else 1)


# ---------------------------------------------------------------------------
# Pure logic
# ---------------------------------------------------------------------------

func _test_volume_math() -> void:
	_check(_approx(_voice.volume_percent_to_db(100), 0.0), "100% maps to 0 dB")
	_check(_approx(_voice.volume_percent_to_db(50), -6.0206, 0.01), "50% maps to about -6.02 dB")
	_check(_approx(db_to_linear(_voice.volume_percent_to_db(50)), 0.5, 0.002), "50% has linear gain 0.5")
	_check(_approx(_voice.volume_percent_to_db(25), -12.0412, 0.01), "25% maps to about -12.04 dB")
	_check(_voice.volume_percent_to_db(0) <= -80.0, "0% maps to the mute floor")
	_check(_voice.volume_percent_to_db(-10) <= -80.0, "negative volume maps to the mute floor")
	_check(_approx(_voice.volume_percent_to_db(150), 0.0), "150 is clamped to 100%")
	var previous := -1000.0
	var monotonic := true
	for percent in range(10, 101, 10):
		var db_value: float = _voice.volume_percent_to_db(percent)
		if db_value < previous - 0.0001:
			monotonic = false
		previous = db_value
	_check(monotonic, "volume dB curve is monotonic")


func _test_level_math() -> void:
	_check(_approx(_voice.level_from_frames(PackedVector2Array()), 0.0), "empty frames -> level 0")
	var silence := PackedVector2Array()
	silence.resize(64)
	_check(_approx(_voice.level_from_frames(silence), 0.0), "silent frames -> level 0")
	var quiet := PackedVector2Array()
	quiet.resize(64)
	quiet.fill(Vector2(0.05, 0.05))
	var quiet_level: float = _voice.level_from_frames(quiet)
	_check(quiet_level > 0.0 and quiet_level < 1.0, "quiet frames -> level in (0, 1)")
	var loud := PackedVector2Array()
	loud.resize(64)
	loud.fill(Vector2(1.0, 1.0))
	_check(_approx(_voice.level_from_frames(loud), 1.0), "full-scale frames clamp to 1.0")
	var signed := PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, 0.5)])
	var signed_level: float = _voice.level_from_frames(signed)
	_check(signed_level > 0.0 and signed_level <= 1.0, "negative samples contribute by magnitude")
	var attacked: float = _voice.step_mic_level(0.0, 0.8, 1.0 / 60.0)
	_check(attacked > 0.0 and attacked <= 0.8, "attack moves quickly toward the target")
	_check(_approx(_voice.step_mic_level(0.5, 0.5, 0.1), 0.5), "a steady target keeps the level")
	var released: float = _voice.step_mic_level(0.8, 0.0, 0.1)
	_check(released < 0.8 and released > 0.0, "release decays gradually")
	_check(_approx(_voice.step_mic_level(0.8, 0.0, 10.0), 0.0), "release reaches 0")
	_check(_voice.step_mic_level(0.2, 99.0, 0.016) <= 1.0, "high target stays clamped to 1")
	_check(_voice.step_mic_level(0.2, -5.0, 0.016) >= 0.0, "low target stays clamped to 0")


# ---------------------------------------------------------------------------
# Devices
# ---------------------------------------------------------------------------

func _test_device_api() -> void:
	var inputs: PackedStringArray = _voice.get_input_devices()
	var outputs: PackedStringArray = _voice.get_output_devices()
	print("VOICE_SETTINGS devices inputs=", inputs, " outputs=", outputs)
	_check(inputs.size() > 0, "input device list is never empty (headless safe)")
	_check(outputs.size() > 0, "output device list is never empty (headless safe)")
	_check(inputs.has("Default"), "input list contains Default")
	_check(outputs.has("Default"), "output list contains Default")
	_check(inputs.has(_voice.get_input_device()), "current input device is listed")
	_check(outputs.has(_voice.get_output_device()), "current output device is listed")
	_check(_voice.get_input_device() == "Default", "fresh default input is Default")
	_check(_voice.get_output_device() == "Default", "fresh default output is Default")

	var before_input: String = _voice.get_input_device()
	_check(_voice.set_input_device("__ndh_missing_input__") == false, "unknown input device is rejected")
	_check(_voice.get_input_device() == before_input, "rejected input keeps the current selection")
	var before_output: String = _voice.get_output_device()
	_check(_voice.set_output_device("__ndh_missing_output__") == false, "unknown output device is rejected")
	_check(_voice.get_output_device() == before_output, "rejected output keeps the current selection")

	# Empty name = system default; the choice is written to user://voice_options.cfg.
	_check(_voice.set_input_device("") == true, "empty input name selects the default")
	_check(_voice.get_input_device() == "Default", "empty input resolves to Default")
	_check(_voice.set_output_device("") == true, "empty output name selects the default")
	_check(_voice.get_output_device() == "Default", "empty output resolves to Default")
	var config := ConfigFile.new()
	_check(config.load(OPTIONS_PATH) == OK, "voice_options.cfg was written")
	_check(str(config.get_value("devices", "input", "")) == "Default", "cfg persists input=Default")
	_check(str(config.get_value("devices", "output", "")) == "Default", "cfg persists output=Default")

	# A persisted device that is no longer present must fall back safely.
	config.set_value("devices", "input", "__ndh_unplugged_input__")
	config.set_value("devices", "output", "__ndh_unplugged_output__")
	config.save(OPTIONS_PATH)
	_voice._load_options()
	_check(_voice.get_input_device() == "Default", "stale saved input falls back to Default")
	_check(_voice.get_output_device() == "Default", "stale saved output falls back to Default")
	_voice._save_options()
	var reloaded := ConfigFile.new()
	reloaded.load(OPTIONS_PATH)
	_check(str(reloaded.get_value("devices", "input", "")) == "Default", "fallback input is saved cleanly")
	_check(str(reloaded.get_value("devices", "output", "")) == "Default", "fallback output is saved cleanly")


## Windowed runs can exercise a real alternate device; headless only has Default.
func _test_input_switch_active() -> void:
	var inputs: PackedStringArray = _voice.get_input_devices()
	var alternate_input := ""
	for device in inputs:
		if device != "Default":
			alternate_input = device
			break
	if alternate_input.is_empty():
		print("VOICE_SETTINGS note: only the Default input is available (headless); input switching is covered by the windowed device check")
		return
	_voice.set_input_device("Default")
	_voice.set_ptt(true)
	_check(_voice.is_ptt_down(), "PTT held before switching input")
	_check(_voice.set_input_device(alternate_input) == true, "alternate input accepted while active")
	_check(_voice.get_input_device() == alternate_input, "alternate input selected")
	_check(not _voice.is_ptt_down(), "input switch releases PTT first")
	_check(not _voice.is_transmitting(), "not transmitting after the input switch")
	_check(_voice.is_active(), "voice stays active after the input switch")
	_check(_voice._capture_effect != null, "capture effect is rebuilt for the new input device")
	_check(_voice._mic_player != null and is_instance_valid(_voice._mic_player), "microphone player is rebuilt")
	_check(_voice.set_input_device("Default") == true, "input switches back to Default")
	await process_frame
	await process_frame


# ---------------------------------------------------------------------------
# Per-player volume
# ---------------------------------------------------------------------------

func _test_volume_api() -> void:
	_check(_voice.get_player_volume(1) == 100, "default player volume is 100")
	_check(_voice.get_player_volume(7) == 100, "unknown seat volume is 100")
	_check(_voice.get_player_volume(-1) == 100, "negative seat returns the default")

	# Values can be set before a playback player exists and survive a reload.
	_voice.set_player_volume(1, 50)
	_voice.set_player_volume(3, 35)
	_check(_voice.get_player_volume(1) == 50, "set_player_volume(1, 50) stored")
	_check(_voice.get_player_volume(3) == 35, "set_player_volume(3, 35) stored")
	_voice._load_options()
	_check(_voice.get_player_volume(1) == 50, "volume 50 persists across reload")
	_check(_voice.get_player_volume(3) == 35, "volume 35 persists across reload")

	# New playback players inherit the persisted volume.
	var player1: AudioStreamPlayer = _replace_playback_player(1)
	var player3: AudioStreamPlayer = _replace_playback_player(3)
	_check(player1 != null and is_instance_valid(player1), "playback player 1 created")
	_check(player3 != null and is_instance_valid(player3), "playback player 3 created")
	if player1 != null:
		_check(_approx(player1.volume_db, _voice.volume_percent_to_db(50)),
			"new player 1 uses the persisted 50% volume")
	if player3 != null:
		_check(_approx(player3.volume_db, _voice.volume_percent_to_db(35)),
			"new player 3 uses the persisted 35% volume")

	# Existing players are updated immediately.
	_voice.set_player_volume(1, 75)
	_check(player1 != null and _approx(player1.volume_db, _voice.volume_percent_to_db(75)),
		"existing player 1 volume updates to 75%")
	_voice.set_player_volume(1, 0)
	_check(_voice.get_player_volume(1) == 0, "volume 0 stored")
	_check(player1 != null and player1.volume_db <= -80.0, "volume 0 sets the -80 dB mute floor")
	_check(player1 != null and db_to_linear(player1.volume_db) < 0.001, "volume 0 is effectively silent")
	_voice.set_player_volume(1, 150)
	_check(_voice.get_player_volume(1) == 100, "150 clamps to 100")
	_check(player1 != null and _approx(player1.volume_db, 0.0), "clamped 100 restores 0 dB")
	_voice.set_player_volume(1, -20)
	_check(_voice.get_player_volume(1) == 0, "-20 clamps to 0")
	_voice.set_player_volume(1, 37)
	_check(_voice.get_player_volume(1) == 37, "37 stored")
	_check(player1 != null and _approx(player1.volume_db, _voice.volume_percent_to_db(37)),
		"player 1 applies 37% volume")
	_voice.set_player_volume(-1, 30)
	_check(_voice.get_player_volume(-1) == 100, "negative seat index is ignored")

	# File contents: seat -> percent, string keys, persisted by set_player_volume.
	var config := ConfigFile.new()
	_check(config.load(OPTIONS_PATH) == OK, "cfg loads after volume changes")
	var saved_raw: Variant = config.get_value("volumes", "players", {})
	var saved: Dictionary = {}
	if saved_raw is Dictionary:
		saved = saved_raw
	_check(int(saved.get("1", -1)) == 37, "cfg persists seat 1 volume 37")
	_check(int(saved.get("3", -1)) == 35, "cfg persists seat 3 volume 35")

	# reset_player_volumes affects players and persisted state, not devices.
	_voice.reset_player_volumes()
	_check(_voice.get_player_volume(1) == 100 and _voice.get_player_volume(3) == 100,
		"reset_player_volumes restores 100")
	_check(player1 != null and _approx(player1.volume_db, 0.0),
		"reset_player_volumes restores player 1 to 0 dB")
	_check(player3 != null and _approx(player3.volume_db, 0.0),
		"reset_player_volumes restores player 3 to 0 dB")
	var after_reset := ConfigFile.new()
	after_reset.load(OPTIONS_PATH)
	var after_saved_raw: Variant = after_reset.get_value("volumes", "players", {})
	var after_saved: Dictionary = {}
	if after_saved_raw is Dictionary:
		after_saved = after_saved_raw
	_check(after_saved.is_empty(), "reset_player_volumes clears persisted overrides")

	# reset_voice_options resets volumes too.
	_voice.set_player_volume(1, 60)
	_voice.reset_voice_options()
	_check(_voice.get_player_volume(1) == 100, "reset_voice_options restores player volume")
	_check(player1 != null and _approx(player1.volume_db, 0.0),
		"reset_voice_options restores player 1 to 0 dB")


# ---------------------------------------------------------------------------
# Microphone level
# ---------------------------------------------------------------------------

func _test_mic_level() -> void:
	_check(_voice.get_mic_level() >= 0.0 and _voice.get_mic_level() <= 1.0,
		"idle mic level is within 0..1")
	_check(_approx(_voice.get_mic_level(), 0.0), "idle mic level starts at 0")
	_check(not _voice.is_mic_testing(), "mic test is idle by default")

	# Non-PTT: a raised level falls smoothly rather than snapping.
	_voice._mic_level = 0.8
	await create_timer(0.12).timeout
	var mid: float = _voice.get_mic_level()
	_check(mid < 0.8 and mid > 0.1, "non-PTT microphone level decays gradually")
	await create_timer(0.9).timeout
	_check(_voice.get_mic_level() <= 0.01, "non-PTT microphone level reaches 0")
	_check(_voice.get_mic_level() >= 0.0 and _voice.get_mic_level() <= 1.0,
		"decayed mic level stays within 0..1")

	# Holding PTT keeps the level interface valid even without a capture device.
	_voice.set_ptt(true)
	await process_frame
	_check(_voice.is_ptt_down(), "PTT can be held headlessly")
	_check(_voice.is_transmitting(), "PTT is transmitting when the mic is not muted")
	_check(_voice.get_mic_level() >= 0.0 and _voice.get_mic_level() <= 1.0,
		"PTT mic level is within 0..1")
	_voice.set_ptt(false)
	await process_frame
	_check(not _voice.is_ptt_down(), "PTT releases")

	# Dedicated test capture: meters without pressing PTT or sending packets.
	var seq_before: int = _voice._send_seq
	_voice.set_mic_test(true)
	_check(_voice.is_mic_testing(), "set_mic_test(true) starts the local test capture")
	_check(not _voice.is_ptt_down(), "mic test does not press PTT")
	_check(not _voice.is_transmitting(), "mic test does not transmit")
	await create_timer(0.05).timeout
	_check(_voice.get_mic_level() >= 0.0 and _voice.get_mic_level() <= 1.0,
		"mic test level is within 0..1")
	_voice.set_mic_test(false)
	_check(not _voice.is_mic_testing(), "set_mic_test(false) stops the local test capture")
	_check(_voice._send_seq == seq_before, "mic test sends no voice packets")


# ---------------------------------------------------------------------------
# Overlay
# ---------------------------------------------------------------------------

func _test_overlay() -> void:
	_check(VoiceSettingsOverlay.show_overlay(null) == null, "show_overlay(null) is safe")
	_host = Control.new()
	_host.name = "VoiceSettingsTestHost"
	_host.theme = Kit.make_theme()
	root.add_child(_host)
	_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame

	_voice.reset_player_volumes()
	var close_calls := {"count": 0}
	var overlay: Control = VoiceSettingsOverlay.show_overlay(_host, func() -> void: close_calls["count"] += 1)
	_check(overlay != null, "overlay created")
	if overlay == null:
		return
	await process_frame
	await process_frame
	_check(is_instance_valid(overlay) and overlay.visible, "overlay is visible")
	_check(overlay.get_parent() == _host, "overlay is parented to the host")
	_check(overlay.z_index > 100, "overlay z-index is above rules/reconnect overlays")
	_check(overlay.mouse_filter == Control.MOUSE_FILTER_STOP, "overlay blocks clicks to the table")

	var duplicate: Control = VoiceSettingsOverlay.show_overlay(_host, Callable())
	_check(duplicate == overlay, "show_overlay reuses an already-open overlay")

	var input_option: OptionButton = overlay.find_child("InputDeviceOption", true, false) as OptionButton
	var output_option: OptionButton = overlay.find_child("OutputDeviceOption", true, false) as OptionButton
	var rescan_button: Button = overlay.find_child("RescanDevicesButton", true, false) as Button
	var device_hint: Label = overlay.find_child("DeviceHintLabel", true, false) as Label
	var mic_button: Button = overlay.find_child("MicTestButton", true, false) as Button
	var mic_bar: ProgressBar = overlay.find_child("MicLevelBar", true, false) as ProgressBar
	var mic_label: Label = overlay.find_child("MicLevelLabel", true, false) as Label
	var mic_hint: Label = overlay.find_child("MicHintLabel", true, false) as Label
	var reset_button: Button = overlay.find_child("ResetVoiceDefaultsButton", true, false) as Button
	var close_button: Button = overlay.find_child("CloseVoiceSettingsButton", true, false) as Button
	_check(input_option != null, "input device OptionButton exists")
	_check(output_option != null, "output device OptionButton exists")
	_check(rescan_button != null, "rescan button exists")
	_check(device_hint != null, "device hint label exists")
	_check(mic_button != null, "hold-to-test mic button exists")
	_check(mic_bar != null, "microphone level bar exists")
	_check(mic_label != null, "microphone level label exists")
	_check(mic_hint != null and mic_hint.text.contains("建议戴耳机"), "mic hint recommends headphones")
	_check(reset_button != null, "restore-defaults button exists")
	_check(close_button != null, "close button exists")

	var inputs: PackedStringArray = _voice.get_input_devices()
	var outputs: PackedStringArray = _voice.get_output_devices()
	if input_option != null:
		_check(input_option.item_count == inputs.size(), "input OptionButton lists every device")
		_check(input_option.selected >= 0 and input_option.selected < input_option.item_count,
			"input OptionButton has a valid selection")
		if input_option.selected >= 0:
			_check(str(input_option.get_item_metadata(input_option.selected)) == _voice.get_input_device(),
				"input OptionButton selects the current device")
	if output_option != null:
		_check(output_option.item_count == outputs.size(), "output OptionButton lists every device")
		_check(output_option.selected >= 0 and output_option.selected < output_option.item_count,
			"output OptionButton has a valid selection")
		if output_option.selected >= 0:
			_check(str(output_option.get_item_metadata(output_option.selected)) == _voice.get_output_device(),
				"output OptionButton selects the current device")
	if mic_bar != null:
		_check(_approx(mic_bar.min_value, 0.0) and _approx(mic_bar.max_value, 100.0),
			"mic level bar range is 0..100")
		_check(mic_label != null and mic_label.text == "0%", "mic level starts at 0%")

	# Per-player rows: human seats 1 and 3 only (own seat 0 and bot seat 2 excluded).
	var slider1: HSlider = overlay.find_child("PlayerVolume_1", true, false) as HSlider
	var slider3: HSlider = overlay.find_child("PlayerVolume_3", true, false) as HSlider
	_check(slider1 != null, "slider for human seat 1 (Alice) exists")
	_check(slider3 != null, "slider for human seat 3 (Bob) exists")
	_check(overlay.find_child("PlayerVolume_0", true, false) == null, "no slider for the local seat")
	_check(overlay.find_child("PlayerVolume_2", true, false) == null, "no slider for the bot seat")
	var name1: Label = overlay.find_child("PlayerName_1", true, false) as Label
	var name3: Label = overlay.find_child("PlayerName_3", true, false) as Label
	_check(name1 != null and name1.text == "Alice", "seat 1 shows the player name")
	_check(name3 != null and name3.text == "Bob", "seat 3 shows the player name")
	var value1: Label = overlay.find_child("PlayerVolumeValue_1", true, false) as Label
	if slider1 != null:
		_check(_approx(slider1.min_value, 0.0) and _approx(slider1.max_value, 100.0) and _approx(slider1.step, 1.0),
			"player volume slider range is 0..100 step 1")
		_check(int(round(slider1.value)) == 100, "player volume slider starts at 100")

	var player1: AudioStreamPlayer = _voice._playback_players.get(1)
	if slider1 != null:
		slider1.value = 35.0
		await process_frame
		_check(_voice.get_player_volume(1) == 35, "slider change updates Voice volume to 35")
		_check(player1 != null and _approx(player1.volume_db, _voice.volume_percent_to_db(35)),
			"slider change applies to the existing playback player")
		_check(value1 != null and value1.text == "35%", "slider value label shows 35%")
		slider1.value = 0.0
		await process_frame
		_check(_voice.get_player_volume(1) == 0, "slider 0 sets the Voice volume to 0")
		_check(player1 != null and player1.volume_db <= -80.0, "slider 0 mutes the playback player")
		_check(value1 != null and value1.text == "静音", "slider 0 shows 静音")
		slider1.value = 80.0
		await process_frame
		_check(_voice.get_player_volume(1) == 80, "slider 80 updates Voice volume to 80")
	var cfg := ConfigFile.new()
	cfg.load(OPTIONS_PATH)
	var saved_raw: Variant = cfg.get_value("volumes", "players", {})
	var saved: Dictionary = {}
	if saved_raw is Dictionary:
		saved = saved_raw
	_check(int(saved.get("1", -1)) == 80, "slider volume is persisted to cfg")

	# Device pickers call Voice and update the hint. Headless only has Default.
	if input_option != null and input_option.item_count > 0:
		input_option.select(0)
		input_option.item_selected.emit(0)
		await process_frame
		_check(_voice.get_input_device() == str(input_option.get_item_metadata(0)),
			"input OptionButton selection applies to Voice")
		_check(device_hint != null and device_hint.text.contains("输入设备"),
			"device hint updates after input selection")
	if output_option != null and output_option.item_count > 0:
		output_option.select(0)
		output_option.item_selected.emit(0)
		await process_frame
		_check(_voice.get_output_device() == str(output_option.get_item_metadata(0)),
			"output OptionButton selection applies to Voice")
		_check(device_hint != null and device_hint.text.contains("输出设备"),
			"device hint updates after output selection")
	if rescan_button != null:
		rescan_button.pressed.emit()
		await process_frame
		_check(device_hint != null and device_hint.text.contains("重新扫描"), "rescan updates the device hint")
		_check(input_option != null and input_option.item_count == inputs.size(),
			"rescan keeps the input device list")
		_check(output_option != null and output_option.item_count == outputs.size(),
			"rescan keeps the output device list")

	# Hold-to-test microphone: local capture only, never PTT/transmit.
	if mic_button != null:
		mic_button.button_down.emit()
		await process_frame
		_check(_voice.is_mic_testing(), "holding mic test starts Voice.set_mic_test")
		_check(not _voice.is_ptt_down(), "holding mic test does not press PTT")
		_check(mic_button.text.contains("正在测试"), "mic button text changes while held")
		_voice._mic_level = 0.42
		overlay.call("_refresh_mic_display")
		_check(mic_bar != null and int(round(mic_bar.value)) == 42, "mic bar follows Voice.get_mic_level (42%)")
		_check(mic_label != null and mic_label.text == "42%", "mic label shows 42%")
		mic_button.button_up.emit()
		await process_frame
		_check(not _voice.is_mic_testing(), "releasing mic test stops Voice.set_mic_test")
		_check(mic_button.text == "按住测试麦克风", "mic button text is restored on release")
		_voice._mic_level = 0.0
		overlay.call("_refresh_mic_display")
		_check(mic_bar != null and int(round(mic_bar.value)) == 0, "mic bar returns to 0")
		_check(mic_label != null and mic_label.text == "0%", "mic label returns to 0%")

	# Esc closes the overlay and calls on_close exactly once.
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	Input.parse_input_event(esc)
	await process_frame
	await process_frame
	await process_frame
	_check(not is_instance_valid(overlay), "Esc closes the overlay")
	_check(int(close_calls["count"]) == 1, "Esc calls on_close exactly once")
	_check(not _voice.is_mic_testing(), "closing the overlay leaves no mic test running")

	# Reopen: restore defaults, then close via the button.
	close_calls["count"] = 0
	var overlay2: Control = VoiceSettingsOverlay.show_overlay(_host, func() -> void: close_calls["count"] += 1)
	_check(overlay2 != null, "overlay can be reopened after an Esc close")
	if overlay2 == null:
		return
	await process_frame
	await process_frame
	_voice.set_player_volume(1, 25)
	await process_frame
	var reset_button2: Button = overlay2.find_child("ResetVoiceDefaultsButton", true, false) as Button
	var device_hint2: Label = overlay2.find_child("DeviceHintLabel", true, false) as Label
	if reset_button2 != null:
		reset_button2.pressed.emit()
		await process_frame
		_check(_voice.get_player_volume(1) == 100, "restore defaults resets the Voice volume to 100")
		var slider1b: HSlider = overlay2.find_child("PlayerVolume_1", true, false) as HSlider
		_check(slider1b != null and int(round(slider1b.value)) == 100,
			"restore defaults resets the slider to 100")
		var value1b: Label = overlay2.find_child("PlayerVolumeValue_1", true, false) as Label
		_check(value1b != null and value1b.text == "100%", "restore defaults resets the value label")
		_check(_voice.get_input_device() == "Default" and _voice.get_output_device() == "Default",
			"restore defaults resets both devices to Default")
		var reset_cfg := ConfigFile.new()
		reset_cfg.load(OPTIONS_PATH)
		var reset_volumes_raw: Variant = reset_cfg.get_value("volumes", "players", {})
		var reset_volumes: Dictionary = {}
		if reset_volumes_raw is Dictionary:
			reset_volumes = reset_volumes_raw
		_check(reset_volumes.is_empty(), "restore defaults clears persisted volume overrides")
		_check(device_hint2 != null and device_hint2.text.contains("恢复默认"),
			"restore defaults updates the device hint")

	var close_button2: Button = overlay2.find_child("CloseVoiceSettingsButton", true, false) as Button
	if close_button2 != null:
		close_button2.pressed.emit()
		await process_frame
		await process_frame
		await process_frame
		_check(not is_instance_valid(overlay2), "close button closes the overlay")
		_check(int(close_calls["count"]) == 1, "close button calls on_close exactly once")

	# A lobby with only bots/self shows the explanatory hint and no sliders.
	_net.lobby_players = [
		{"peer_id": 1, "name": "房主", "is_bot": false},
		{"peer_id": 3, "name": "电脑玩家 3", "is_bot": true},
	]
	close_calls["count"] = 0
	var overlay3: Control = VoiceSettingsOverlay.show_overlay(_host, func() -> void: close_calls["count"] += 1)
	_check(overlay3 != null, "overlay opens with only bots")
	if overlay3 != null:
		await process_frame
		await process_frame
		_check(overlay3.find_child("NoPlayersLabel", true, false) != null,
			"bot-only lobby shows the empty-volume hint")
		_check(overlay3.find_children("PlayerVolume_*", "HSlider", true, false).is_empty(),
			"bot-only lobby has no volume sliders")
		var close_button3: Button = overlay3.find_child("CloseVoiceSettingsButton", true, false) as Button
		if close_button3 != null:
			close_button3.pressed.emit()
			await process_frame
			await process_frame
			await process_frame
			_check(int(close_calls["count"]) == 1, "bot-only overlay closes with one on_close call")

	_host.queue_free()
	_host = null
	await process_frame
	await process_frame
