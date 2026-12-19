extends SceneTree
## Headless checks for the procedural SFX module:
##   * all 12 events synthesise valid, non-silent 16-bit AudioStreamWAVs and cache
##   * playback is throttled per event and the AudioStreamPlayer pool is lazy
##   * enable/disable, toggle and volume persist to a TEMP user:// file
##   * unknown events and disabled playback are harmless
## Run: Godot_v4.8-stable_win64.exe --headless --path game --script res://tests/test_sfx.gd

const Sfx = preload("res://scripts/sfx.gd")

var _failures: Array = []
var _settings_path := ""


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error("SFX_TEST: " + message)


func _remove_file(path: String) -> void:
	var absolute: String = ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


## SceneTreeTimer is unreliable in `--headless --script` startup, so wait on
## the frame loop with a real-time deadline for the throttle checks.
func _wait_msec(msec: int) -> void:
	var deadline: int = Time.get_ticks_msec() + msec
	while Time.get_ticks_msec() < deadline:
		await process_frame


func _run() -> void:
	await process_frame
	_settings_path = "user://audio_options_ux_test_%d.cfg" % OS.get_process_id()
	_remove_file(_settings_path)
	Sfx.set_settings_path(_settings_path)
	await process_frame

	# --- Defaults on a fresh settings file -------------------------------
	_check(Sfx.is_enabled(), "fresh settings should default to enabled")
	_check(is_equal_approx(Sfx.get_volume_db(), Sfx.DEFAULT_VOLUME_DB), "fresh settings should use the default volume")
	_check(Sfx.settings_path() == _settings_path, "settings path override should be active")
	_check(Sfx.EVENT_NAMES.size() >= 12, "should expose at least 12 events")
	for required in ["click", "select", "discard", "seal", "declare", "inspect", "coin", "pass", "timer", "win", "lose", "error"]:
		_check(Sfx.has_event(required), "missing required event: " + required)
	_check(not Sfx.has_event("definitely_not_an_event"), "unknown event should not be reported as known")
	_check(Sfx.get_stream("definitely_not_an_event") == null, "unknown event should not produce a stream")
	_check(not Sfx.play("definitely_not_an_event"), "playing an unknown event should return false")

	# --- Synthesis: every event ------------------------------------------
	var built: int = 0
	for event_value in Sfx.EVENT_NAMES:
		var event_name: String = str(event_value)
		var stream: AudioStreamWAV = Sfx.get_stream(event_name)
		_check(stream != null, "event did not build a stream: " + event_name)
		if stream == null:
			continue
		built += 1
		_check(Sfx.get_stream(event_name) == stream, "stream should be cached: " + event_name)
		_check(stream.format == AudioStreamWAV.FORMAT_16_BITS, "not 16-bit PCM: " + event_name)
		_check(stream.mix_rate == Sfx.MIX_RATE, "unexpected mix rate: " + event_name)
		_check(not stream.stereo, "expected mono stream: " + event_name)
		_check(stream.loop_mode == AudioStreamWAV.LOOP_DISABLED, "stream should not loop: " + event_name)
		_check(stream.data.size() >= 400, "stream too short: " + event_name)
		_check(stream.data.size() % 2 == 0, "16-bit data must use whole samples: " + event_name)
		var length: float = stream.get_length()
		_check(length > 0.03 and length < 1.2, "unexpected length %.3f for %s" % [length, event_name])
		var peak: int = 0
		for offset in range(0, stream.data.size(), 2):
			var sample: int = stream.data.decode_s16(offset)
			peak = maxi(peak, absi(sample))
		_check(peak > 1000, "stream is nearly silent: " + event_name)
		_check(peak < 32000, "stream is clipping: " + event_name)
	_check(built == Sfx.EVENT_NAMES.size(), "not every event built: %d / %d" % [built, Sfx.EVENT_NAMES.size()])
	_check(Sfx.preload_events() == Sfx.EVENT_NAMES.size(), "preload_events should build every event")

	# --- Playback + lazy player pool under the scene-tree root ------------
	_check(Sfx.play("click"), "first play should dispatch a sound")
	var pool: Node = root.get_node_or_null(Sfx.SOUND_ROOT_NAME)
	_check(pool != null, "player root should be created lazily under the scene-tree root")
	if pool != null:
		var players: int = 0
		for child in pool.get_children():
			if child is AudioStreamPlayer:
				players += 1
				_check(is_equal_approx((child as AudioStreamPlayer).volume_db, Sfx.get_volume_db()), "pool player volume should match the setting")
		_check(players == Sfx.PLAYER_POOL_SIZE, "expected %d persistent players, got %d" % [Sfx.PLAYER_POOL_SIZE, players])
	var played: int = 0
	for event_value in Sfx.EVENT_NAMES:
		var event_name: String = str(event_value)
		if event_name == "click":
			continue
		if Sfx.play(event_name):
			played += 1
	_check(played == Sfx.EVENT_NAMES.size() - 1, "every distinct event should be playable once (played %d)" % played)
	if pool != null:
		for child in pool.get_children():
			if child is AudioStreamPlayer:
				_check((child as AudioStreamPlayer).stream != null, "every pool player should have been used by the event sweep")

	# --- Throttle window expires ------------------------------------------
	await _wait_msec(90)
	_check(Sfx.play("click"), "the same event should play again after the throttle window")
	_check(not Sfx.play("click"), "a second immediate play should be throttled")
	await _wait_msec(70)
	_check(Sfx.play("click"), "throttle should clear again after waiting")
	_check(not Sfx.play("click"), "immediate replay after the wait should be throttled again")

	# --- Enable / disable + persistence -----------------------------------
	Sfx.set_enabled(false)
	_check(not Sfx.is_enabled(), "set_enabled(false) should disable playback")
	_check(FileAccess.file_exists(_settings_path), "settings file should be written after toggling")
	_check(not Sfx.play("coin"), "disabled playback should return false")
	var pool_after_disable: Node = root.get_node_or_null(Sfx.SOUND_ROOT_NAME)
	if pool_after_disable != null:
		for child in pool_after_disable.get_children():
			if child is AudioStreamPlayer:
				_check(not (child as AudioStreamPlayer).playing, "players should stop when sound is disabled")
	Sfx.set_settings_path(_settings_path)
	_check(not Sfx.is_enabled(), "disabled state should survive a settings reload")
	Sfx.set_enabled(true)
	Sfx.set_settings_path(_settings_path)
	_check(Sfx.is_enabled(), "enabled state should survive a settings reload")
	_check(Sfx.toggle_enabled() == false, "toggle_enabled should flip enabled to false and return the new state")
	_check(not Sfx.is_enabled(), "toggle_enabled(false) should be observable via is_enabled")
	_check(Sfx.toggle_enabled(), "toggle_enabled should flip back to enabled")

	# --- Volume: clamped, applied, persisted ------------------------------
	Sfx.set_volume_db(-999.0)
	_check(is_equal_approx(Sfx.get_volume_db(), Sfx.MIN_VOLUME_DB), "volume should clamp to the minimum")
	Sfx.set_volume_db(99.0)
	_check(is_equal_approx(Sfx.get_volume_db(), Sfx.MAX_VOLUME_DB), "volume should clamp to the maximum")
	Sfx.set_volume_db(-17.5)
	Sfx.set_settings_path(_settings_path)
	_check(is_equal_approx(Sfx.get_volume_db(), -17.5), "volume should persist across a settings reload")
	var saved_config := ConfigFile.new()
	_check(saved_config.load(_settings_path) == OK, "settings file should be readable as ConfigFile")
	if saved_config.load(_settings_path) == OK:
		_check(bool(saved_config.get_value("audio", "enabled", false)), "enabled=true should be stored in [audio]")
		_check(is_equal_approx(float(saved_config.get_value("audio", "volume_db", 0.0)), -17.5), "volume_db should be stored in [audio]")

	# --- Cleanup: delete the temp file, never touch the real settings ------
	_remove_file(_settings_path)
	Sfx.set_settings_path(Sfx.SETTINGS_PATH)
	_check(not FileAccess.file_exists(_settings_path), "temp settings file should be cleaned up")
	Sfx.shutdown()
	await process_frame
	await process_frame
	_check(root.get_node_or_null(Sfx.SOUND_ROOT_NAME) == null, "shutdown should free the persistent player pool")
	await _wait_msec(150)

	if _failures.is_empty():
		print("SFX_TEST_OK events=%d players=%d" % [Sfx.EVENT_NAMES.size(), Sfx.PLAYER_POOL_SIZE])
		quit(0)
	else:
		print("SFX_TEST_FAILED count=%d" % _failures.size())
		for failure in _failures:
			print("  - ", failure)
		quit(1)
