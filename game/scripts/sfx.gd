extends RefCounted
## Procedural UI / table sound effects. No external audio assets are needed:
## every short tone is synthesised once into an AudioStreamWAV and cached.
##
## Usage (from any script):
##   const Sfx = preload("res://scripts/sfx.gd")
##   Sfx.play("click")
##   Sfx.set_enabled(false); Sfx.set_volume_db(-14.0)
##
## Settings persist in user://audio_options.cfg (default: enabled, -8 dB).
## Playback is headless-safe and lazily creates a small pool of persistent
## AudioStreamPlayers under the scene-tree root. The same event is throttled
## for a short window so a burst of UI callbacks cannot machine-gun the sound.

const SETTINGS_PATH := "user://audio_options.cfg"
const SETTINGS_SECTION := "audio"
const SOUND_ROOT_NAME := "SfxPlayers"
const MIX_RATE := 22050
const DEFAULT_VOLUME_DB := -8.0
const MIN_VOLUME_DB := -40.0
const MAX_VOLUME_DB := 0.0
const PLAYER_POOL_SIZE := 3

const WAVE_SINE := 0
const WAVE_TRIANGLE := 1
const WAVE_SQUARE := 2
const WAVE_NOISE := 3

## Public event names. At least these 12 are always available.
const EVENT_NAMES := [
	"click", "select", "discard", "seal", "declare", "inspect",
	"coin", "pass", "timer", "win", "lose", "error",
]

## Each event is a list of parts: [start_hz, end_hz, seconds, wave, amplitude].
## "gap" is the silence inserted between parts, "gain" the master trim and
## "throttle_ms" the minimum interval between two plays of the same event.
const EVENTS := {
	"click": {
		"parts": [[880.0, 760.0, 0.035, WAVE_SINE, 0.8]],
		"gap": 0.0, "gain": 0.55, "throttle_ms": 30,
	},
	"select": {
		"parts": [[660.0, 660.0, 0.03, WAVE_TRIANGLE, 0.6], [990.0, 990.0, 0.055, WAVE_TRIANGLE, 0.55]],
		"gap": 0.006, "gain": 0.5, "throttle_ms": 35,
	},
	"discard": {
		"parts": [[430.0, 180.0, 0.11, WAVE_NOISE, 0.55], [260.0, 150.0, 0.07, WAVE_TRIANGLE, 0.4]],
		"gap": 0.006, "gain": 0.42, "throttle_ms": 45,
	},
	"seal": {
		"parts": [[1500.0, 500.0, 0.025, WAVE_NOISE, 0.7], [160.0, 65.0, 0.13, WAVE_SINE, 0.95]],
		"gap": 0.004, "gain": 0.62, "throttle_ms": 60,
	},
	"declare": {
		"parts": [[587.33, 587.33, 0.06, WAVE_TRIANGLE, 0.7], [880.0, 880.0, 0.09, WAVE_TRIANGLE, 0.75]],
		"gap": 0.01, "gain": 0.5, "throttle_ms": 50,
	},
	"inspect": {
		"parts": [[196.0, 196.0, 0.05, WAVE_SQUARE, 0.4], [294.0, 587.0, 0.17, WAVE_TRIANGLE, 0.65]],
		"gap": 0.02, "gain": 0.48, "throttle_ms": 80,
	},
	"coin": {
		"parts": [[1318.5, 1318.5, 0.06, WAVE_SINE, 0.7], [1760.0, 1760.0, 0.18, WAVE_SINE, 0.65]],
		"gap": 0.005, "gain": 0.42, "throttle_ms": 40,
	},
	"pass": {
		"parts": [[392.0, 392.0, 0.07, WAVE_TRIANGLE, 0.6], [329.6, 329.6, 0.11, WAVE_TRIANGLE, 0.55]],
		"gap": 0.01, "gain": 0.42, "throttle_ms": 50,
	},
	"timer": {
		"parts": [[1040.0, 1040.0, 0.045, WAVE_SINE, 0.7], [780.0, 780.0, 0.05, WAVE_SINE, 0.65]],
		"gap": 0.035, "gain": 0.36, "throttle_ms": 90,
	},
	"win": {
		"parts": [
			[523.25, 523.25, 0.11, WAVE_TRIANGLE, 0.65], [659.25, 659.25, 0.11, WAVE_TRIANGLE, 0.65],
			[783.99, 783.99, 0.11, WAVE_TRIANGLE, 0.7], [1046.5, 1046.5, 0.3, WAVE_SINE, 0.75],
		],
		"gap": 0.015, "gain": 0.5, "throttle_ms": 150,
	},
	"lose": {
		"parts": [
			[392.0, 392.0, 0.14, WAVE_TRIANGLE, 0.65], [329.63, 329.63, 0.14, WAVE_TRIANGLE, 0.6],
			[261.63, 261.63, 0.32, WAVE_SINE, 0.65],
		],
		"gap": 0.015, "gain": 0.48, "throttle_ms": 150,
	},
	"error": {
		"parts": [[174.6, 174.6, 0.07, WAVE_SQUARE, 0.55], [155.6, 155.6, 0.11, WAVE_SQUARE, 0.55]],
		"gap": 0.025, "gain": 0.42, "throttle_ms": 80,
	},
}

static var _settings_path: String = SETTINGS_PATH
static var _enabled: bool = true
static var _volume_db: float = DEFAULT_VOLUME_DB
static var _loaded: bool = false
static var _streams: Dictionary = {}
static var _players: Array = []
static var _player_root: Node
static var _cleanup_root: Window
static var _next_player: int = 0
static var _last_played_msec: Dictionary = {}


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

static func event_names() -> Array:
	return EVENT_NAMES.duplicate()


static func has_event(event_name: String) -> bool:
	return EVENTS.has(event_name)


## Play a short event. Returns true only when a sound was actually dispatched
## (false when disabled, unknown, throttled, or no scene tree is available).
static func play(event_name: String) -> bool:
	_ensure_loaded()
	if not _enabled:
		return false
	if not EVENTS.has(event_name):
		return false
	var definition: Dictionary = EVENTS[event_name] as Dictionary
	var now: int = Time.get_ticks_msec()
	var throttle_ms: int = int(definition.get("throttle_ms", 40))
	var last_ms: int = int(_last_played_msec.get(event_name, -1000000))
	if now - last_ms < throttle_ms:
		return false
	var stream: AudioStreamWAV = get_stream(event_name)
	if stream == null:
		return false
	if not _ensure_players():
		return false
	var player_count: int = _players.size()
	if player_count <= 0:
		return false
	var player: AudioStreamPlayer = _players[_next_player % player_count] as AudioStreamPlayer
	_next_player = (_next_player + 1) % player_count
	if player == null or not is_instance_valid(player):
		return false
	player.stream = stream
	player.volume_db = _volume_db
	player.play()
	_last_played_msec[event_name] = now
	return true


## Return the cached (or freshly synthesised) stream for an event.
## Useful for tests and for warming the cache before a sound is needed.
static func get_stream(event_name: String) -> AudioStreamWAV:
	if not EVENTS.has(event_name):
		return null
	if _streams.has(event_name):
		var cached: Variant = _streams[event_name]
		if cached is AudioStreamWAV:
			return cached as AudioStreamWAV
	var stream: AudioStreamWAV = _build_stream(event_name)
	if stream != null:
		_streams[event_name] = stream
	return stream


## Synthesise every event up-front so the first play has no generation hitch.
static func preload_events() -> int:
	var built: int = 0
	for event_name in EVENT_NAMES:
		if get_stream(str(event_name)) != null:
			built += 1
	return built


static func set_enabled(value: bool) -> void:
	_ensure_loaded()
	_enabled = value
	if not _enabled:
		_stop_all()
	_save_settings()


static func is_enabled() -> bool:
	_ensure_loaded()
	return _enabled


static func toggle_enabled() -> bool:
	_ensure_loaded()
	set_enabled(not _enabled)
	return _enabled


## Clamped to [-40, 0] dB; the default (-8 dB) is moderate.
static func set_volume_db(value: float) -> void:
	_ensure_loaded()
	_volume_db = clampf(value, MIN_VOLUME_DB, MAX_VOLUME_DB)
	for player in _players:
		if player is AudioStreamPlayer and is_instance_valid(player):
			(player as AudioStreamPlayer).volume_db = _volume_db
	_save_settings()


static func get_volume_db() -> float:
	_ensure_loaded()
	return _volume_db


## Point the settings file somewhere else. Intended for tests; call with no
## argument (or the default path) to go back to user://audio_options.cfg.
static func set_settings_path(path: String) -> void:
	_settings_path = path if not path.is_empty() else SETTINGS_PATH
	_loaded = false


static func settings_path() -> String:
	return _settings_path


## Forget in-memory settings and re-read the settings file on next use.
static func reload_settings() -> void:
	_loaded = false
	_ensure_loaded()


## Stop playback, free the persistent players and drop the synthesised cache.
## Only needed for tests / clean teardown; normal gameplay keeps the cache warm.
static func shutdown() -> void:
	_stop_all()
	_players.clear()
	_streams.clear()
	_last_played_msec.clear()
	_next_player = 0
	if _player_root != null and is_instance_valid(_player_root):
		_player_root.queue_free()
	_player_root = null


## Drop all static references when the scene-tree root is going away (app
## quit). The root frees its children itself; clearing the caches here keeps
## the engine's exit ObjectDB check quiet.
static func _drop_runtime_refs() -> void:
	_players.clear()
	_streams.clear()
	_last_played_msec.clear()
	_next_player = 0
	_player_root = null
	_cleanup_root = null


# ---------------------------------------------------------------------------
# Settings persistence
# ---------------------------------------------------------------------------

static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_enabled = true
	_volume_db = DEFAULT_VOLUME_DB
	var config := ConfigFile.new()
	if config.load(_settings_path) != OK:
		return
	var enabled_value: Variant = config.get_value(SETTINGS_SECTION, "enabled", true)
	if enabled_value is bool:
		_enabled = bool(enabled_value)
	var volume_value: Variant = config.get_value(SETTINGS_SECTION, "volume_db", DEFAULT_VOLUME_DB)
	if volume_value is float or volume_value is int:
		_volume_db = clampf(float(volume_value), MIN_VOLUME_DB, MAX_VOLUME_DB)


static func _save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value(SETTINGS_SECTION, "enabled", _enabled)
	config.set_value(SETTINGS_SECTION, "volume_db", _volume_db)
	config.save(_settings_path)


# ---------------------------------------------------------------------------
# AudioStreamPlayer pool (lazy, persistent under the scene-tree root)
# ---------------------------------------------------------------------------

static func _ensure_players() -> bool:
	var main_loop: MainLoop = Engine.get_main_loop()
	if not (main_loop is SceneTree):
		return false
	var tree: SceneTree = main_loop as SceneTree
	var root: Window = tree.root
	if root == null or not is_instance_valid(root):
		return false
	if not is_instance_valid(_cleanup_root) or _cleanup_root != root:
		_cleanup_root = root
		root.tree_exiting.connect(func() -> void:
			_stop_all()
			_drop_runtime_refs()
		)
	if _player_root == null or not is_instance_valid(_player_root) or not _player_root.is_inside_tree():
		var existing: Node = root.get_node_or_null(SOUND_ROOT_NAME)
		if existing == null:
			_player_root = Node.new()
			_player_root.name = SOUND_ROOT_NAME
			root.add_child(_player_root)
		else:
			_player_root = existing
	# Reconcile the bookkeeping array with the real children (reuses a pool
	# that survived a scene change or a manual shutdown).
	var live_players: Array = []
	for child in _player_root.get_children():
		if child is AudioStreamPlayer and is_instance_valid(child):
			live_players.append(child)
	_players = live_players
	var index: int = _players.size()
	while _players.size() < PLAYER_POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.name = "SfxPlayer%d" % index
		player.volume_db = _volume_db
		_player_root.add_child(player)
		_players.append(player)
		index += 1
	return not _players.is_empty()


static func _stop_all() -> void:
	for player in _players:
		if player is AudioStreamPlayer and is_instance_valid(player):
			(player as AudioStreamPlayer).stop()


# ---------------------------------------------------------------------------
# Procedural synthesis
# ---------------------------------------------------------------------------

static func _build_stream(event_name: String) -> AudioStreamWAV:
	var definition_value: Variant = EVENTS.get(event_name, null)
	if not (definition_value is Dictionary):
		return null
	var definition: Dictionary = definition_value as Dictionary
	var parts_value: Variant = definition.get("parts", [])
	if not (parts_value is Array):
		return null
	var parts: Array = parts_value as Array
	if parts.is_empty():
		return null
	var gap: float = float(definition.get("gap", 0.0))
	var gain: float = float(definition.get("gain", 0.5))
	var gap_samples: int = int(round(gap * float(MIX_RATE)))
	var total_samples: int = gap_samples * maxi(0, parts.size() - 1)
	for part_value in parts:
		var part: Array = part_value as Array
		total_samples += int(round(maxf(0.005, float(part[2])) * float(MIX_RATE)))
	var data := PackedByteArray()
	data.resize(total_samples * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("ndh_sfx:" + event_name)
	var cursor: int = 0
	for part_index in range(parts.size()):
		var part: Array = parts[part_index] as Array
		var freq_from: float = float(part[0])
		var freq_to: float = float(part[1])
		var duration: float = maxf(0.005, float(part[2]))
		var wave_id: int = int(part[3])
		var amplitude: float = float(part[4])
		var part_samples: int = int(round(duration * float(MIX_RATE)))
		var attack: float = minf(0.004, duration * 0.3)
		var phase: float = 0.0
		for sample_index in range(part_samples):
			var t: float = float(sample_index) / float(MIX_RATE)
			var progress: float = float(sample_index) / float(maxi(1, part_samples - 1))
			var frequency: float = lerpf(freq_from, freq_to, progress)
			phase += frequency / float(MIX_RATE)
			var wave_value: float = 0.0
			match wave_id:
				WAVE_SINE:
					wave_value = sin(TAU * phase)
				WAVE_TRIANGLE:
					wave_value = 4.0 * absf(phase - floorf(phase + 0.5)) - 1.0
				WAVE_SQUARE:
					wave_value = 1.0 if fposmod(phase, 1.0) < 0.5 else -1.0
				_:
					wave_value = rng.randf_range(-1.0, 1.0)
			var attack_gain: float = minf(1.0, t / attack)
			var decay: float = pow(1.0 - progress, 1.45)
			var sample_value: float = wave_value * attack_gain * decay * amplitude * gain
			var pcm: int = int(round(clampf(sample_value, -1.0, 1.0) * 32767.0))
			data.encode_s16(cursor * 2, pcm)
			cursor += 1
		if part_index < parts.size() - 1:
			cursor += gap_samples
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = MIX_RATE
	stream.stereo = false
	stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	stream.data = data
	return stream
