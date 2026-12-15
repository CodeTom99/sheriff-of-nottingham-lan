extends Node
## Global display options (autoload "DisplayOptions").
## Persisted in user://display_options.cfg so the choice carries across launches.

signal options_changed

const CONFIG_PATH := "user://display_options.cfg"
const FPS_FOLLOW := "follow"
const FPS_60 := "60"
const FPS_UNLIMITED := "unlimited"
const FPS_MODES := [FPS_FOLLOW, FPS_60, FPS_UNLIMITED]
const FPS_LABELS := [
	"跟随显示器（垂直同步）",
	"60 FPS（省电）",
	"无上限（关闭垂直同步）",
]

var fps_mode: String = FPS_FOLLOW
var fullscreen := false


func _ready() -> void:
	_load_config()
	_apply_fps_mode()
	if fullscreen and not _is_headless():
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F11 or event.physical_keycode == KEY_F11:
			toggle_fullscreen()
			get_viewport().set_input_as_handled()


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _load_config() -> void:
	var config := ConfigFile.new()
	if config.load(CONFIG_PATH) != OK:
		return
	var saved_mode := str(config.get_value("display", "fps_mode", FPS_FOLLOW))
	if saved_mode in FPS_MODES:
		fps_mode = saved_mode
	fullscreen = bool(config.get_value("display", "fullscreen", false))


func _save_config() -> void:
	var config := ConfigFile.new()
	config.set_value("display", "fps_mode", fps_mode)
	config.set_value("display", "fullscreen", fullscreen)
	config.save(CONFIG_PATH)


func _apply_fps_mode() -> void:
	match fps_mode:
		FPS_60:
			_set_vsync(true)
			Engine.max_fps = 60
		FPS_UNLIMITED:
			_set_vsync(false)
			Engine.max_fps = 0
		_:
			_set_vsync(true)
			Engine.max_fps = 0


func _set_vsync(enabled: bool) -> void:
	if _is_headless():
		return
	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if enabled else DisplayServer.VSYNC_DISABLED)


func set_fps_mode(mode: String) -> void:
	if not (mode in FPS_MODES):
		return
	fps_mode = mode
	_apply_fps_mode()
	_save_config()
	options_changed.emit()


func set_fullscreen(value: bool) -> void:
	if not _is_headless():
		var target := DisplayServer.WINDOW_MODE_FULLSCREEN if value else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != target:
			DisplayServer.window_set_mode(target)
	fullscreen = value
	_save_config()
	options_changed.emit()


func toggle_fullscreen() -> void:
	set_fullscreen(not fullscreen)


func fps_mode_label(mode: String) -> String:
	var index := FPS_MODES.find(mode)
	return FPS_LABELS[index] if index >= 0 else FPS_LABELS[0]


func fps_mode_summary() -> String:
	match fps_mode:
		FPS_60:
			return "固定 60 FPS（省电）"
		FPS_UNLIMITED:
			return "无上限（关闭垂直同步）"
		_:
			return "跟随显示器刷新率（垂直同步）"


func screen_info_text() -> String:
	if _is_headless():
		return "无窗口测试模式"
	var screen := DisplayServer.window_get_current_screen()
	var size := DisplayServer.screen_get_size(screen)
	var hz := DisplayServer.screen_get_refresh_rate(screen)
	var hz_text := "%d Hz" % int(round(hz)) if hz > 0.0 else "刷新率未知"
	return "当前显示器 %d×%d · %s" % [size.x, size.y, hz_text]
