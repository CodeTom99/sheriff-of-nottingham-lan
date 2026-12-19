extends Control
## Kit-themed voice settings overlay (v1.2).
##
## Open from the table's voice panel:
##     const VoiceSettingsOverlay = preload("res://scripts/voice_settings_overlay.gd")
##     _voice_settings_overlay = VoiceSettingsOverlay.show_overlay(self, Callable(self, "_on_voice_settings_closed"))
##
## Contents: input/output device pickers + rescan, a hold-to-test microphone
## meter (local capture only, no voice packets sent), per-player listening
## volume sliders for the other human seats and "restore defaults".
## The overlay looks up /root/Voice and /root/Net through Node.call so it can
## also be exercised from headless tests and any plain Control host.

const Kit = preload("res://scripts/ui_kit.gd")

const OVERLAY_NAME := "VoiceSettingsOverlay"
const OVERLAY_Z_INDEX := 110 # above rules_reference (100) and reconnect (90)
const DEFAULT_DEVICE := "Default"
const DEFAULT_VOLUME := 100
const MIC_TEST_HINT := "建议戴耳机。按住按钮只在本地检测麦克风电平，不会向其他玩家发送语音。"

var _on_close := Callable()
var _closed := false
var _voice: Node
var _net: Node
var _refreshing := false
var _mic_testing := false

var _input_option: OptionButton
var _output_option: OptionButton
var _rescan_button: Button
var _device_hint: Label
var _mic_bar: ProgressBar
var _mic_label: Label
var _mic_test_button: Button
var _mic_hint: Label
var _players_box: VBoxContainer
var _empty_players_label: Label
var _volume_rows: Dictionary = {}
var _reset_button: Button
var _close_button: Button


## Builds and shows the overlay under `host` (usually the game table). `on_close`
## is called once after an explicit close (button, Esc or programmatic _close()).
## Returns the overlay Control, or the existing overlay if one is already open.
static func show_overlay(host: Control, on_close: Callable = Callable()) -> Control:
	if host == null or not is_instance_valid(host):
		return null
	var existing := host.get_node_or_null(OVERLAY_NAME)
	if existing != null and is_instance_valid(existing) and existing is Control and not existing.is_queued_for_deletion():
		return existing as Control
	var overlay: Control = new()
	overlay.name = OVERLAY_NAME
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.z_index = OVERLAY_Z_INDEX
	overlay.theme = Kit.make_theme()
	overlay.set("_on_close", on_close)
	host.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return overlay


func _ready() -> void:
	_voice = _find_autoload("Voice")
	_net = _find_autoload("Net")
	_build_ui()
	_refresh_device_options()
	_refresh_volume_rows()
	_refresh_mic_display()
	set_process(true)
	set_process_input(true)
	if _close_button != null:
		_close_button.call_deferred("grab_focus")


func _exit_tree() -> void:
	# Never leave the microphone capture running after the overlay disappears.
	if _has_voice():
		_voice.call("set_mic_test", false)
	_mic_testing = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if _mic_testing:
			_stop_mic_test()
			_set_mic_hint(MIC_TEST_HINT, Kit.MUTED)


func _input(event: InputEvent) -> void:
	if _closed:
		return
	var is_escape := false
	if event is InputEventKey:
		var key := event as InputEventKey
		is_escape = key.pressed and not key.echo and (
			key.keycode == KEY_ESCAPE or key.physical_keycode == KEY_ESCAPE)
	if not is_escape and event.is_action_pressed("ui_cancel"):
		is_escape = true
	if not is_escape:
		return
	# An open device popup consumes Esc itself (closes the popup only).
	if _is_device_popup_open():
		return
	var viewport := get_viewport()
	if viewport != null:
		viewport.set_input_as_handled()
	_close()


func _process(_delta: float) -> void:
	if _closed:
		return
	_refresh_mic_display()


# ---------------------------------------------------------------------------
# UI construction
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.025, 0.017, 0.011, 0.84)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := Kit.make_panel(Kit.flat_style(Color(0.09, 0.065, 0.043, 0.985), Color("#9d7e48"), 2, 14, 28, 22))
	panel.name = "VoiceSettingsPanel"
	panel.custom_minimum_size = Vector2(900, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	panel.add_child(column)
	column.add_child(Kit.make_title("语音设置", 34))
	column.add_child(Kit.make_label("设备与逐人音量即时生效，设置会保存在本机。", 15, Kit.MUTED, true))

	# --- Devices ---
	column.add_child(_section_label("设备"))
	column.add_child(_build_device_row("输入设备", true))
	column.add_child(_build_device_row("输出设备", false))
	_device_hint = Kit.make_label("选择后立即生效；切换输入设备会重新打开麦克风，正在按住说话时会先释放。", 13, Kit.MUTED, true)
	_device_hint.name = "DeviceHintLabel"
	column.add_child(_device_hint)
	column.add_child(Kit.make_hsep())

	# --- Microphone self-test ---
	column.add_child(_section_label("麦克风自检"))
	var mic_row := HBoxContainer.new()
	mic_row.add_theme_constant_override("separation", 12)
	column.add_child(mic_row)
	_mic_bar = ProgressBar.new()
	_mic_bar.name = "MicLevelBar"
	_mic_bar.min_value = 0.0
	_mic_bar.max_value = 100.0
	_mic_bar.step = 1.0
	_mic_bar.value = 0.0
	_mic_bar.show_percentage = false
	_mic_bar.custom_minimum_size = Vector2(0, 22)
	_mic_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mic_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_mic_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mic_bar.add_theme_stylebox_override("background", Kit.flat_style(Color("#1a130d"), Color("#56422d"), 1, 6, 0, 2))
	_mic_bar.add_theme_stylebox_override("fill", Kit.flat_style(Color("#c69a48"), Color("#f0cf86"), 1, 6, 0, 2))
	mic_row.add_child(_mic_bar)
	_mic_label = Kit.make_label("0%", 18, Kit.GOLD_BRIGHT)
	_mic_label.name = "MicLevelLabel"
	_mic_label.custom_minimum_size = Vector2(64, 0)
	_mic_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	mic_row.add_child(_mic_label)

	var mic_controls := HBoxContainer.new()
	mic_controls.add_theme_constant_override("separation", 12)
	column.add_child(mic_controls)
	_mic_test_button = Kit.make_button("按住测试麦克风", "primary")
	_mic_test_button.name = "MicTestButton"
	_mic_test_button.focus_mode = Control.FOCUS_ALL
	_mic_test_button.custom_minimum_size = Vector2(220, 44)
	_mic_test_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_mic_test_button.button_down.connect(_on_mic_test_down)
	_mic_test_button.button_up.connect(_on_mic_test_up)
	mic_controls.add_child(_mic_test_button)
	_mic_hint = Kit.make_label(MIC_TEST_HINT, 13, Kit.MUTED, true)
	_mic_hint.name = "MicHintLabel"
	_mic_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mic_controls.add_child(_mic_hint)
	column.add_child(Kit.make_hsep())

	# --- Per-player listening volumes ---
	column.add_child(_section_label("逐人音量"))
	column.add_child(Kit.make_label("拖动滑块调整其他真人玩家的收听音量，0 为静音；电脑玩家不在此列。", 13, Kit.MUTED, true))
	_players_box = VBoxContainer.new()
	_players_box.name = "PlayerVolumeList"
	_players_box.add_theme_constant_override("separation", 6)
	column.add_child(_players_box)
	column.add_child(Kit.make_hsep())

	# --- Bottom row ---
	var bottom := HBoxContainer.new()
	bottom.name = "BottomRow"
	bottom.add_theme_constant_override("separation", 12)
	column.add_child(bottom)
	var footer_hint := Kit.make_label("“静音自己 / 关闭收听”仍由牌桌语音面板控制。", 13, Kit.MUTED, true)
	footer_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(footer_hint)
	_reset_button = Kit.make_button("恢复默认", "ghost")
	_reset_button.name = "ResetVoiceDefaultsButton"
	_reset_button.focus_mode = Control.FOCUS_ALL
	_reset_button.custom_minimum_size = Vector2(140, 44)
	_reset_button.pressed.connect(_on_reset_pressed)
	bottom.add_child(_reset_button)
	_close_button = Kit.make_button("关闭", "primary")
	_close_button.name = "CloseVoiceSettingsButton"
	_close_button.focus_mode = Control.FOCUS_ALL
	_close_button.custom_minimum_size = Vector2(140, 44)
	_close_button.pressed.connect(_close)
	bottom.add_child(_close_button)


func _section_label(text: String) -> Label:
	return Kit.make_label(text, 19, Kit.GOLD_BRIGHT)


func _build_device_row(title: String, is_input: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "InputDeviceRow" if is_input else "OutputDeviceRow"
	row.add_theme_constant_override("separation", 10)
	var label := Kit.make_label(title, 17, Kit.TEXT)
	label.custom_minimum_size = Vector2(96, 0)
	row.add_child(label)
	var option := OptionButton.new()
	option.custom_minimum_size = Vector2(0, 42)
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.fit_to_longest_item = false
	option.clip_text = true
	option.focus_mode = Control.FOCUS_ALL
	option.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if is_input:
		option.name = "InputDeviceOption"
		option.item_selected.connect(_on_input_device_selected)
		_input_option = option
		row.add_child(option)
		_rescan_button = Kit.make_button("重扫设备", "ghost")
		_rescan_button.name = "RescanDevicesButton"
		_rescan_button.focus_mode = Control.FOCUS_ALL
		_rescan_button.custom_minimum_size = Vector2(118, 42)
		_rescan_button.pressed.connect(_on_rescan_pressed)
		row.add_child(_rescan_button)
	else:
		option.name = "OutputDeviceOption"
		option.item_selected.connect(_on_output_device_selected)
		_output_option = option
		row.add_child(option)
	return row


# ---------------------------------------------------------------------------
# Devices
# ---------------------------------------------------------------------------

func _refresh_device_options() -> void:
	_refreshing = true
	_fill_device_option(_input_option, _voice_devices(true), _voice_current_device(true))
	_fill_device_option(_output_option, _voice_devices(false), _voice_current_device(false))
	_refreshing = false


func _fill_device_option(option: OptionButton, devices: PackedStringArray, current: String) -> void:
	if option == null or not is_instance_valid(option):
		return
	option.clear()
	var selected := -1
	for device in devices:
		var label := "%s（系统默认）" % device if device == DEFAULT_DEVICE else device
		option.add_item(label)
		var item_index := option.item_count - 1
		option.set_item_metadata(item_index, device)
		if device == current:
			selected = item_index
	if selected < 0 and not current.is_empty():
		# Keep a saved-but-absent device visible instead of silently replacing it.
		option.add_item("%s（当前不可用）" % current)
		selected = option.item_count - 1
		option.set_item_metadata(selected, current)
	if selected < 0 and option.item_count > 0:
		selected = 0
	if selected >= 0:
		option.select(selected)
		option.tooltip_text = _option_device(option)


func _voice_devices(input_devices: bool) -> PackedStringArray:
	var fallback := PackedStringArray([DEFAULT_DEVICE])
	if not _has_voice():
		return fallback
	var raw: Variant = _voice.call("get_input_devices") if input_devices else _voice.call("get_output_devices")
	if raw is PackedStringArray:
		var devices: PackedStringArray = raw
		if devices.is_empty():
			devices.append(DEFAULT_DEVICE)
		return devices
	return fallback


func _voice_current_device(input_devices: bool) -> String:
	if _has_voice():
		var raw: Variant = _voice.call("get_input_device") if input_devices else _voice.call("get_output_device")
		if raw is String and not str(raw).is_empty():
			return str(raw)
	return DEFAULT_DEVICE


func _option_device(option: OptionButton) -> String:
	if option == null or not is_instance_valid(option) or option.selected < 0:
		return ""
	var raw: Variant = option.get_item_metadata(option.selected)
	if raw is String and not str(raw).is_empty():
		return str(raw)
	return option.get_item_text(option.selected)


func _pretty_device(device: String) -> String:
	return "%s（系统默认）" % device if device == DEFAULT_DEVICE else device


func _on_input_device_selected(index: int) -> void:
	if _refreshing:
		return
	var device := _device_at(_input_option, index)
	if device.is_empty():
		return
	var changed := false
	if _has_voice():
		var result: Variant = _voice.call("set_input_device", device)
		changed = bool(result)
	if changed:
		_set_device_hint("输入设备已切换为：%s" % _pretty_device(device), true)
	else:
		_set_device_hint("无法切换到该输入设备，已保留当前设备。", false)
		_refresh_device_options()


func _on_output_device_selected(index: int) -> void:
	if _refreshing:
		return
	var device := _device_at(_output_option, index)
	if device.is_empty():
		return
	var changed := false
	if _has_voice():
		var result: Variant = _voice.call("set_output_device", device)
		changed = bool(result)
	if changed:
		_set_device_hint("输出设备已切换为：%s" % _pretty_device(device), true)
	else:
		_set_device_hint("无法切换到该输出设备，已保留当前设备。", false)
		_refresh_device_options()


func _device_at(option: OptionButton, index: int) -> String:
	if option == null or not is_instance_valid(option):
		return ""
	if index < 0 or index >= option.item_count:
		return ""
	var raw: Variant = option.get_item_metadata(index)
	if raw is String and not str(raw).is_empty():
		return str(raw)
	return option.get_item_text(index)


func _on_rescan_pressed() -> void:
	_refresh_device_options()
	_set_device_hint("已重新扫描音频设备。", true)


func _set_device_hint(text: String, ok: bool) -> void:
	if _device_hint == null or not is_instance_valid(_device_hint):
		return
	_device_hint.text = text
	_device_hint.add_theme_color_override("font_color", Kit.TEXT if ok else Kit.RED)


func _is_device_popup_open() -> bool:
	if _input_option != null and is_instance_valid(_input_option):
		if _input_option.get_popup().visible:
			return true
	if _output_option != null and is_instance_valid(_output_option):
		if _output_option.get_popup().visible:
			return true
	return false


# ---------------------------------------------------------------------------
# Microphone self-test
# ---------------------------------------------------------------------------

func _on_mic_test_down() -> void:
	if _mic_testing:
		return
	if not _voice_active():
		_set_mic_hint("语音尚未启用（请先进入牌桌并开启语音）。", Kit.RED)
		return
	_mic_testing = true
	if _mic_test_button != null and is_instance_valid(_mic_test_button):
		_mic_test_button.text = "正在测试…松开停止"
	_set_mic_hint("正在采集麦克风…松开按钮停止。建议戴耳机，测试不会发送语音。", Kit.GOLD_BRIGHT)
	if _has_voice():
		_voice.call("set_mic_test", true)


func _on_mic_test_up() -> void:
	if not _mic_testing:
		return
	_stop_mic_test()
	_set_mic_hint(MIC_TEST_HINT, Kit.MUTED)


func _stop_mic_test() -> void:
	if _mic_testing:
		_mic_testing = false
		if _has_voice():
			_voice.call("set_mic_test", false)
	if _mic_test_button != null and is_instance_valid(_mic_test_button):
		_mic_test_button.text = "按住测试麦克风"


func _set_mic_hint(text: String, color: Color) -> void:
	if _mic_hint == null or not is_instance_valid(_mic_hint):
		return
	_mic_hint.text = text
	_mic_hint.add_theme_color_override("font_color", color)


func _refresh_mic_display() -> void:
	var level := 0.0
	if _has_voice():
		var raw: Variant = _voice.call("get_mic_level")
		if raw is float or raw is int:
			level = clampf(float(raw), 0.0, 1.0)
	var percent := int(round(level * 100.0))
	if _mic_bar != null and is_instance_valid(_mic_bar):
		_mic_bar.value = float(percent)
	if _mic_label != null and is_instance_valid(_mic_label):
		_mic_label.text = "%d%%" % percent


# ---------------------------------------------------------------------------
# Per-player volumes
# ---------------------------------------------------------------------------

func _refresh_volume_rows() -> void:
	if _players_box == null or not is_instance_valid(_players_box):
		return
	for child in _players_box.get_children():
		_players_box.remove_child(child)
		child.queue_free()
	_volume_rows.clear()
	_empty_players_label = null

	var players: Array = []
	var my_index := -1
	if _net != null and is_instance_valid(_net):
		var raw_players: Variant = _net.get("lobby_players")
		if raw_players is Array:
			players = raw_players
		var raw_my: Variant = _net.get("my_index")
		if raw_my is int or raw_my is float:
			my_index = int(raw_my)

	var rows_added := 0
	for index in range(players.size()):
		if index == my_index:
			continue
		var raw_entry: Variant = players[index]
		if not (raw_entry is Dictionary):
			continue
		var entry: Dictionary = raw_entry
		if bool(entry.get("is_bot", false)) or _is_bot_index(index):
			continue
		_add_volume_row(index, str(entry.get("name", "玩家 %d" % (index + 1))))
		rows_added += 1
	if rows_added == 0:
		_empty_players_label = Kit.make_label("当前没有其他真人玩家（电脑玩家不适用逐人音量）。", 15, Kit.MUTED, true)
		_empty_players_label.name = "NoPlayersLabel"
		_players_box.add_child(_empty_players_label)


func _is_bot_index(index: int) -> bool:
	if _net != null and is_instance_valid(_net) and _net.has_method("is_bot_player"):
		return bool(_net.call("is_bot_player", index))
	return false


func _add_volume_row(index: int, player_name: String) -> void:
	var row := HBoxContainer.new()
	row.name = "PlayerVolumeRow_%d" % index
	row.add_theme_constant_override("separation", 12)
	_players_box.add_child(row)

	var name_label := Kit.make_label(player_name, 17, Kit.TEXT)
	name_label.name = "PlayerName_%d" % index
	name_label.custom_minimum_size = Vector2(190, 0)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.tooltip_text = player_name
	row.add_child(name_label)

	var slider := HSlider.new()
	slider.name = "PlayerVolume_%d" % index
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 1.0
	slider.value = float(_player_volume(index))
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size = Vector2(320, 28)
	slider.focus_mode = Control.FOCUS_ALL
	slider.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	slider.add_theme_stylebox_override("slider", Kit.flat_style(Color("#1a130d"), Color("#56422d"), 1, 4, 0, 4))
	slider.add_theme_stylebox_override("grabber_area", Kit.flat_style(Color("#c69a48"), Color("#f0cf86"), 1, 4, 0, 4))
	slider.add_theme_stylebox_override("grabber_area_highlight", Kit.flat_style(Color("#e0b45e"), Color("#fff0bf"), 1, 4, 0, 4))
	slider.value_changed.connect(_on_player_volume_changed.bind(index))
	row.add_child(slider)

	var value_label := Kit.make_label("100%", 17, Kit.GOLD_BRIGHT)
	value_label.name = "PlayerVolumeValue_%d" % index
	value_label.custom_minimum_size = Vector2(72, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)

	_volume_rows[index] = {"slider": slider, "label": value_label}
	_update_volume_label(index)


func _on_player_volume_changed(value: float, index: int) -> void:
	if _refreshing:
		return
	var percent := clampi(int(round(value)), 0, 100)
	if _has_voice():
		_voice.call("set_player_volume", index, percent)
	_update_volume_label(index)


func _update_volume_label(index: int) -> void:
	var raw: Variant = _volume_rows.get(index)
	if not (raw is Dictionary):
		return
	var data: Dictionary = raw
	var label: Label = data.get("label")
	var slider: HSlider = data.get("slider")
	if label == null or not is_instance_valid(label) or slider == null or not is_instance_valid(slider):
		return
	var percent := clampi(int(round(slider.value)), 0, 100)
	label.text = "静音" if percent <= 0 else "%d%%" % percent
	label.add_theme_color_override("font_color", Kit.RED if percent <= 0 else Kit.GOLD_BRIGHT)


func _sync_volume_controls() -> void:
	for index in _volume_rows.keys():
		var raw: Variant = _volume_rows[index]
		if not (raw is Dictionary):
			continue
		var data: Dictionary = raw
		var slider: HSlider = data.get("slider")
		if slider == null or not is_instance_valid(slider):
			continue
		var target := float(_player_volume(int(index)))
		if not is_equal_approx(slider.value, target):
			slider.set_value_no_signal(target)
		_update_volume_label(int(index))


func _player_volume(index: int) -> int:
	if _has_voice():
		var raw: Variant = _voice.call("get_player_volume", index)
		if raw is int or raw is float:
			return clampi(int(raw), 0, 100)
	return DEFAULT_VOLUME


# ---------------------------------------------------------------------------
# Reset / close
# ---------------------------------------------------------------------------

func _on_reset_pressed() -> void:
	_stop_mic_test()
	if _has_voice():
		_voice.call("reset_voice_options")
	_refresh_device_options()
	_sync_volume_controls()
	_set_device_hint("已恢复默认：系统默认输入/输出设备，所有玩家音量 100%。", true)
	_set_mic_hint(MIC_TEST_HINT, Kit.MUTED)


func _close() -> void:
	if _closed:
		return
	_closed = true
	_stop_mic_test()
	set_process(false)
	var callback := _on_close
	_on_close = Callable()
	queue_free()
	if callback.is_valid():
		callback.call()


# ---------------------------------------------------------------------------
# Autoload helpers
# ---------------------------------------------------------------------------

func _find_autoload(node_name: String) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	return tree.root.get_node_or_null(node_name)


func _has_voice() -> bool:
	return _voice != null and is_instance_valid(_voice)


func _voice_active() -> bool:
	if not _has_voice():
		return false
	return bool(_voice.call("is_active"))
