extends Control
## Title screen: create a LAN room or join one by IP, plus onboarding/settings.

const Kit = preload("res://scripts/ui_kit.gd")
const RulesReference = preload("res://scripts/rules_reference.gd")
const TutorialOverlay = preload("res://scripts/tutorial_overlay.gd")
const ProfileOverlay = preload("res://scripts/profile_overlay.gd")
const Sfx = preload("res://scripts/sfx.gd")
const TIPS_SEEN_PATH := "user://tips_seen_v1"
const TUTORIAL_SEEN_PATH := "user://tutorial_seen_v2"

var _name_edit: LineEdit
var _port_spin: SpinBox
var _password_edit: LineEdit
var _address_edit: LineEdit
var _host_button: Button
var _join_button: Button
var _status_label: Label
var _quit_button: Button
var _joining_deadline_ms := -1
var _cold_resume_wait := false
var _fps_option: OptionButton
var _fullscreen_check: CheckBox
var _sfx_check: CheckBox
var _display_hint: Label
var _settings_overlay: Control
var _resume_box: PanelContainer
var _resume_rows: VBoxContainer
var _resume_label: Label
var _resume_button: Button
var _resume_ignore_button: Button
var _resume_client_label: Label
var _resume_client_button: Button
var _resume_client_ignore_button: Button
var _resume_mode := ""


func _ready() -> void:
	theme = Kit.make_theme()
	Kit.add_background(self, 0.38)
	var window_icon: Texture2D = Kit.runtime_texture(Kit.APP_ICON_PATH)
	if window_icon != null:
		var icon_image := window_icon.get_image()
		if icon_image != null:
			DisplayServer.set_icon(icon_image)
	_build()
	DisplayOptions.options_changed.connect(_sync_display_controls)
	_sync_display_controls()
	Net.joined_lobby.connect(_on_joined_lobby)
	Net.join_failed.connect(_on_join_failed)
	Net.game_started.connect(_on_game_started)
	var pending_message := Net.consume_message()
	if not pending_message.is_empty():
		_show_status(pending_message, false)
	_refresh_resume_box()
	call_deferred("_maybe_show_first_tutorial")


func _process(_delta: float) -> void:
	if _joining_deadline_ms > 0 and Time.get_ticks_msec() > _joining_deadline_ms:
		_joining_deadline_ms = -1
		if _cold_resume_wait:
			_cold_resume_wait = false
			Net.discard_saved_client_session()
			Net.leave_session()
			_set_busy(false)
			_refresh_resume_box()
			_show_status("连接超时：上一局可能已经结束；可重新创建或加入房间。", true)
		elif Net.is_client:
			Net.leave_session()
			_set_busy(false)
			_show_status("连接超时：请确认房主的 IP、端口和防火墙设置。", true)
	if _cold_resume_wait and Net.is_client and Net.game_active and not Net.local_view.is_empty():
		_cold_resume_wait = false
		_joining_deadline_ms = -1
		get_tree().change_scene_to_file("res://scenes/game_table.tscn")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and _settings_overlay != null and _settings_overlay.visible:
		_close_settings()
		get_viewport().set_input_as_handled()


func _build() -> void:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 48)
	margin.add_theme_constant_override("margin_right", 48)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 24)
	scroll.add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 18)
	margin.add_child(root)

	# Header.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 18)
	root.add_child(header)
	var icon_texture: Texture2D = Kit.runtime_texture(Kit.APP_ICON_PATH)
	if icon_texture != null:
		var icon := TextureRect.new()
		icon.texture = icon_texture
		icon.custom_minimum_size = Vector2(82, 82)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		header.add_child(icon)
	var title_box := VBoxContainer.new()
	title_box.add_theme_constant_override("separation", 0)
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_box)
	title_box.add_child(Kit.make_title("诺丁汉警长", 58))
	title_box.add_child(Kit.make_label("SHERIFF OF NOTTINGHAM  ·  PRIVATE LAN EDITION", 15, Kit.GOLD_DIM))
	var tag := Kit.make_label("私人局域网版", 16, Kit.GOLD)
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(tag)

	# Main body.
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 44)
	root.add_child(body)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 12)
	body.add_child(left)
	var pitch := Kit.make_label(
		"带上你的货物，穿过诺丁汉的城门。\n你可以如实申报，也可以偷偷夹带；可以收买关长，也可以赌他不敢开袋。",
		20, Kit.TEXT, true)
	left.add_child(pitch)
	left.add_child(_make_bullet("3–5 人轮流担任关长；可加电脑玩家，或单人 + 2+ 电脑"))
	left.add_child(_make_bullet("申报货物 · 接受贿赂 · 抽查走私"))
	left.add_child(_make_bullet("建好房间后，把大厅显示的 IP 和端口告诉朋友"))
	left.add_child(_make_bullet("游戏内语音：按住 V 或按住屏幕按钮说话"))
	left.add_child(_make_card_fan())
	var warning := Kit.make_label(
		"仅供本机与局域网朋友间游玩，请勿公开传播、上传或商用。",
		15, Kit.MUTED, true)
	left.add_child(warning)

	var connection_panel := Kit.make_dark_panel(22, 20)
	connection_panel.custom_minimum_size = Vector2(540, 0)
	body.add_child(connection_panel)
	var form := VBoxContainer.new()
	form.add_theme_constant_override("separation", 10)
	connection_panel.add_child(form)

	form.add_child(Kit.make_label("准备进入诺丁汉", 28, Kit.GOLD_BRIGHT))
	_build_resume_box(form)

	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 10)
	form.add_child(name_row)
	var name_label := Kit.make_label("昵称", 17, Kit.MUTED)
	name_label.custom_minimum_size = Vector2(64, 0)
	name_row.add_child(name_label)
	_name_edit = LineEdit.new()
	_name_edit.text = "玩家%d" % (100 + randi() % 900)
	_name_edit.placeholder_text = "你的名字（最多 12 个字）"
	_name_edit.max_length = 24
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(_name_edit)

	var port_row := HBoxContainer.new()
	port_row.add_theme_constant_override("separation", 10)
	form.add_child(port_row)
	var port_label := Kit.make_label("端口", 17, Kit.MUTED)
	port_label.custom_minimum_size = Vector2(64, 0)
	port_row.add_child(port_label)
	_port_spin = SpinBox.new()
	_port_spin.min_value = 1024
	_port_spin.max_value = 65535
	_port_spin.value = Net.DEFAULT_PORT
	_port_spin.step = 1
	_port_spin.custom_minimum_size = Vector2(150, 0)
	port_row.add_child(_port_spin)
	port_row.add_child(Kit.make_label("房主和所有玩家必须使用同一个端口", 14, Kit.MUTED))

	var password_row := HBoxContainer.new()
	password_row.add_theme_constant_override("separation", 10)
	form.add_child(password_row)
	var password_label := Kit.make_label("房间密码", 17, Kit.MUTED)
	password_label.custom_minimum_size = Vector2(64, 0)
	password_row.add_child(password_label)
	_password_edit = LineEdit.new()
	_password_edit.placeholder_text = "可选；房主创建时设置，加入者填写相同密码"
	_password_edit.max_length = 24
	_password_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_password_edit.tooltip_text = "留空 = 无密码。创建房间时作为房门密码；加入时填写房主设置的密码。"
	password_row.add_child(_password_edit)

	form.add_child(Kit.make_hsep())
	form.add_child(Kit.make_label("创建房间", 22, Kit.GOLD_BRIGHT))
	form.add_child(Kit.make_label("你当房主。创建后把大厅里显示的局域网地址告诉朋友。", 14, Kit.MUTED, true))
	_host_button = Kit.make_button("创建房间", "primary")
	form.add_child(_host_button)
	_host_button.pressed.connect(_on_host_pressed)

	form.add_child(Kit.make_hsep())
	form.add_child(Kit.make_label("加入房间", 22, Kit.GOLD_BRIGHT))
	form.add_child(Kit.make_label("输入房主大厅里显示的 IP 地址；房间设了密码就填在“房间密码”。", 14, Kit.MUTED, true))
	_address_edit = LineEdit.new()
	_address_edit.placeholder_text = "例如 192.168.1.20"
	form.add_child(_address_edit)
	_join_button = Kit.make_button("加入房间")
	form.add_child(_join_button)
	_join_button.pressed.connect(_on_join_pressed)

	_status_label = Kit.make_label("", 15, Kit.MUTED, true)
	_status_label.custom_minimum_size = Vector2(0, 40)
	form.add_child(_status_label)

	# Footer.
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	root.add_child(footer)
	var footer_note := Kit.make_label("私人同人 · 不使用任何官方美术素材", 14, Kit.MUTED)
	footer_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_note)
	var tutorial_button := Kit.make_button("新手教学", "ghost")
	footer.add_child(tutorial_button)
	tutorial_button.pressed.connect(_on_tutorial_pressed)
	var profile_button := Kit.make_button("战绩", "ghost")
	footer.add_child(profile_button)
	profile_button.pressed.connect(_on_profile_pressed)
	var rules_button := Kit.make_button("玩法速查", "ghost")
	footer.add_child(rules_button)
	rules_button.pressed.connect(_on_rules_pressed)
	var settings_button := Kit.make_button("设置", "ghost")
	footer.add_child(settings_button)
	settings_button.pressed.connect(_open_settings)
	_quit_button = Kit.make_button("退出游戏", "ghost")
	footer.add_child(_quit_button)
	_quit_button.pressed.connect(_on_quit_pressed)
	_build_settings_overlay()
	call_deferred("_focus_name_edit")


func _build_resume_box(parent: VBoxContainer) -> void:
	_resume_box = PanelContainer.new()
	_resume_box.visible = false
	_resume_box.add_theme_stylebox_override("panel", Kit.flat_style(Color(0.20, 0.145, 0.07, 0.96), Kit.GOLD, 1, 8, 10, 7))
	parent.add_child(_resume_box)
	_resume_rows = VBoxContainer.new()
	_resume_rows.add_theme_constant_override("separation", 6)
	_resume_box.add_child(_resume_rows)


func _make_resume_row(host_mode: bool) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_resume_rows.add_child(row)
	var label := Kit.make_label("", 14, Kit.TEXT, true)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var button := Kit.make_button("恢复上一局" if host_mode else "继续上一局", "primary")
	button.custom_minimum_size = Vector2(130, 34)
	row.add_child(button)
	if host_mode:
		button.pressed.connect(_on_resume_host_pressed)
	else:
		button.pressed.connect(_on_resume_client_pressed)
	var ignore_button := Kit.make_button("忽略", "ghost")
	ignore_button.custom_minimum_size = Vector2(62, 34)
	row.add_child(ignore_button)
	if host_mode:
		ignore_button.pressed.connect(_on_resume_host_ignore_pressed)
	else:
		ignore_button.pressed.connect(_on_resume_client_ignore_pressed)
	return {"label": label, "button": button, "ignore": ignore_button}


func _refresh_resume_box() -> void:
	if _resume_box == null or _resume_rows == null:
		return
	Kit.clear_children(_resume_rows)
	_resume_label = null
	_resume_button = null
	_resume_ignore_button = null
	_resume_client_label = null
	_resume_client_button = null
	_resume_client_ignore_button = null
	_resume_mode = ""
	var host_saved: bool = Net.has_saved_host_session()
	var client_saved: bool = Net.has_saved_client_session()
	if host_saved:
		var host_row := _make_resume_row(true)
		var summary: Dictionary = Net.get_saved_host_summary()
		var phase_names := {"market": "市场", "load": "装袋", "declaration": "申报", "inspection": "检查", "round_end": "本轮结束", "game_over": "终局"}
		var phase_name: String = str(phase_names.get(str(summary.get("phase", "")), str(summary.get("phase", ""))))
		(host_row["label"] as Label).text = "发现未完成的房主对局：%d 人 · 第 %d/%d 轮（%s）。可恢复并等待朋友重连。" % [
			int(summary.get("player_count", 0)), int(summary.get("round", 0)),
			int(summary.get("total_rounds", 0)), phase_name]
		_resume_label = host_row["label"]
		_resume_button = host_row["button"]
		_resume_ignore_button = host_row["ignore"]
		_resume_mode = "host"
	if client_saved:
		var client_row := _make_resume_row(false)
		var saved: Dictionary = Net.get_saved_client_session()
		(client_row["label"] as Label).text = "上次对局（%s:%d）尚未结束，可回到原座位继续。" % [
			str(saved.get("host_ip", "?")), int(saved.get("port", 0))]
		_resume_client_label = client_row["label"]
		_resume_client_button = client_row["button"]
		_resume_client_ignore_button = client_row["ignore"]
		if not host_saved:
			_resume_mode = "client"
			_resume_label = _resume_client_label
			_resume_button = _resume_client_button
			_resume_ignore_button = _resume_client_ignore_button
	_resume_box.visible = host_saved or client_saved


func _build_settings_overlay() -> void:
	_settings_overlay = Control.new()
	_settings_overlay.name = "SettingsOverlay"
	_settings_overlay.z_index = 110
	_settings_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_settings_overlay.visible = false
	add_child(_settings_overlay)
	_settings_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0.025, 0.017, 0.011, 0.82)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_overlay.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_overlay.add_child(center)
	var panel := Kit.make_panel(Kit.flat_style(Color(0.09, 0.065, 0.043, 0.985), Color("#9d7e48"), 2, 14, 28, 22))
	panel.custom_minimum_size = Vector2(760, 0)
	center.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	panel.add_child(col)
	col.add_child(Kit.make_title("游戏设置", 34))
	col.add_child(Kit.make_label("画面 / 帧率", 18, Kit.GOLD_BRIGHT))
	var display_row := HBoxContainer.new()
	display_row.add_theme_constant_override("separation", 10)
	col.add_child(display_row)
	_fps_option = OptionButton.new()
	_fps_option.focus_mode = Control.FOCUS_NONE
	_fps_option.tooltip_text = "跟随显示器：使用垂直同步，帧率跟随显示器刷新率。\n60 FPS：降低耗电和发热，多开时更稳。\n无上限：关闭垂直同步，帧率不受限，耗电和发热最高。"
	for index in range(DisplayOptions.FPS_MODES.size()):
		_fps_option.add_item(DisplayOptions.FPS_LABELS[index], index)
	_fps_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	display_row.add_child(_fps_option)
	_fps_option.item_selected.connect(_on_fps_selected)
	_fullscreen_check = CheckBox.new()
	_fullscreen_check.text = "全屏 F11"
	_fullscreen_check.focus_mode = Control.FOCUS_NONE
	display_row.add_child(_fullscreen_check)
	_fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	_display_hint = Kit.make_label("", 13, Kit.MUTED, true)
	col.add_child(_display_hint)
	col.add_child(Kit.make_hsep())
	col.add_child(Kit.make_label("音效与提示", 18, Kit.GOLD_BRIGHT))
	_sfx_check = CheckBox.new()
	_sfx_check.text = "启用界面与事件音效"
	_sfx_check.focus_mode = Control.FOCUS_NONE
	_sfx_check.tooltip_text = "程序合成音效（按钮、选牌、封袋、开袋、金币、倒计时提醒等），不需要额外音频文件；游戏内语音由牌桌语音面板单独控制。"
	col.add_child(_sfx_check)
	_sfx_check.toggled.connect(_on_sfx_toggled)
	col.add_child(Kit.make_label("音效只影响本机；语音的静音/收听/音量在牌桌“语音设置”里。", 13, Kit.MUTED, true))
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(buttons)
	var close_button := Kit.make_button("完成", "primary")
	close_button.custom_minimum_size = Vector2(140, 40)
	buttons.add_child(close_button)
	close_button.pressed.connect(_close_settings)


func _focus_name_edit() -> void:
	if is_inside_tree() and _name_edit != null and is_instance_valid(_name_edit):
		_name_edit.grab_focus()


func _make_bullet(text: String) -> Label:
	var label := Kit.make_label("◆  " + text, 17, Kit.TEXT, true)
	label.add_theme_color_override("font_color", Kit.PARCHMENT)
	return label


func _make_card_fan() -> Control:
	var fan := Control.new()
	fan.custom_minimum_size = Vector2(560, 250)
	fan.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var specs := [
		{"type": 5, "pos": Vector2(40, 28), "rot": -0.19, "size": Vector2(164, 230)},
		{"type": 0, "pos": Vector2(350, 28), "rot": 0.19, "size": Vector2(164, 230)},
		{"type": 8, "pos": Vector2(195, 0), "rot": 0.0, "size": Vector2(176, 246)},
	]
	for spec in specs:
		var card := Kit.make_card_image(int(spec["type"]), spec["size"])
		card.position = spec["pos"]
		card.size = spec["size"]
		card.rotation = spec["rot"]
		card.pivot_offset = spec["size"] * 0.5
		fan.add_child(card)
	return fan


func _show_status(message: String, is_error: bool) -> void:
	_status_label.text = message
	_status_label.add_theme_color_override("font_color", Kit.RED if is_error else Kit.MUTED)


func _set_busy(busy: bool) -> void:
	_host_button.disabled = busy
	_join_button.disabled = busy
	_name_edit.editable = not busy
	_address_edit.editable = not busy
	_password_edit.editable = not busy
	_port_spin.editable = not busy
	if _resume_button != null:
		_resume_button.disabled = busy
	if _resume_ignore_button != null:
		_resume_ignore_button.disabled = busy
	if _resume_client_button != null:
		_resume_client_button.disabled = busy
	if _resume_client_ignore_button != null:
		_resume_client_ignore_button.disabled = busy


func _sync_display_controls() -> void:
	if _fps_option == null:
		return
	var index := DisplayOptions.FPS_MODES.find(DisplayOptions.fps_mode)
	if index >= 0:
		_fps_option.select(index)
	_fullscreen_check.set_pressed_no_signal(DisplayOptions.fullscreen)
	if _sfx_check != null:
		_sfx_check.set_pressed_no_signal(bool(Sfx.is_enabled()))
	var mode_note := "跟随刷新率（垂直同步）"
	if DisplayOptions.fps_mode == DisplayOptions.FPS_60:
		mode_note = "上限 60 FPS"
	elif DisplayOptions.fps_mode == DisplayOptions.FPS_UNLIMITED:
		mode_note = "帧率无上限（关闭垂直同步）"
	_display_hint.text = "%s · %s" % [DisplayOptions.screen_info_text(), mode_note]


func _on_fps_selected(index: int) -> void:
	if index >= 0 and index < DisplayOptions.FPS_MODES.size():
		DisplayOptions.set_fps_mode(DisplayOptions.FPS_MODES[index])


func _on_fullscreen_toggled(pressed: bool) -> void:
	DisplayOptions.set_fullscreen(pressed)


func _on_sfx_toggled(pressed: bool) -> void:
	Sfx.set_enabled(pressed)
	if pressed:
		Sfx.play("click")


func _open_settings() -> void:
	_refresh_resume_box()
	_sync_display_controls()
	_settings_overlay.visible = true
	Sfx.play("click")


func _close_settings() -> void:
	_settings_overlay.visible = false
	Sfx.play("click")


func _on_rules_pressed() -> void:
	if has_node("RulesOverlay"):
		return
	Sfx.play("click")
	RulesReference.show_overlay(self, {})


func _on_tutorial_pressed() -> void:
	_open_tutorial(false)


func _on_profile_pressed() -> void:
	Sfx.play("click")
	ProfileOverlay.show_overlay(self)


func _open_tutorial(first_time: bool) -> void:
	Sfx.play("click")
	TutorialOverlay.show_overlay(self, Callable(self, "_on_tutorial_closed"))
	if first_time:
		_show_status("新手教学可以随时从主菜单“新手教学”再次打开。", false)


func _on_tutorial_closed() -> void:
	_mark_tutorial_seen()


func _mark_tutorial_seen() -> void:
	for path in [TUTORIAL_SEEN_PATH, TIPS_SEEN_PATH]:
		if FileAccess.file_exists(path):
			continue
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_string("1")
			file.close()


func _maybe_show_first_tutorial() -> void:
	if OS.get_cmdline_args().has("--script"):
		return
	if FileAccess.file_exists(TUTORIAL_SEEN_PATH):
		return
	_open_tutorial(true)


func _discard_pending_sessions() -> void:
	if Net.has_saved_host_session():
		Net.discard_saved_host_session()
	if Net.has_saved_client_session():
		Net.discard_saved_client_session()


func _on_host_pressed() -> void:
	_discard_pending_sessions()
	_set_busy(true)
	_show_status("正在创建房间…", false)
	Sfx.play("click")
	var error := Net.host_game(_name_edit.text, int(_port_spin.value), _password_edit.text)
	if not error.is_empty():
		_set_busy(false)
		_show_status(error, true)
		return
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func _on_join_pressed() -> void:
	_discard_pending_sessions()
	_set_busy(true)
	_show_status("正在连接房主…", false)
	Sfx.play("click")
	var error := Net.join_game(_address_edit.text, int(_port_spin.value), _name_edit.text, _password_edit.text)
	if not error.is_empty():
		_set_busy(false)
		_show_status(error, true)
		return
	_joining_deadline_ms = Time.get_ticks_msec() + 8000


func _on_resume_pressed() -> void:
	if _resume_mode == "host":
		_on_resume_host_pressed()
	elif _resume_mode == "client":
		_on_resume_client_pressed()
	else:
		_refresh_resume_box()


func _on_resume_host_pressed() -> void:
	_set_busy(true)
	_show_status("正在恢复上一局…", false)
	Sfx.play("click")
	var error := Net.restore_saved_host_session()
	if error.is_empty():
		get_tree().change_scene_to_file("res://scenes/game_table.tscn")
		return
	_set_busy(false)
	_show_status(error, true)
	_refresh_resume_box()


func _on_resume_client_pressed() -> void:
	_set_busy(true)
	_show_status("正在连接上一局…", false)
	Sfx.play("click")
	var client_error := Net.resume_saved_client_session()
	if not client_error.is_empty():
		_set_busy(false)
		_show_status(client_error, true)
		_refresh_resume_box()
		return
	_cold_resume_wait = true
	_joining_deadline_ms = Time.get_ticks_msec() + 30000


func _on_resume_ignore_pressed() -> void:
	if _resume_mode == "host":
		_on_resume_host_ignore_pressed()
	elif _resume_mode == "client":
		_on_resume_client_ignore_pressed()
	else:
		_refresh_resume_box()


func _on_resume_host_ignore_pressed() -> void:
	Net.discard_saved_host_session()
	Sfx.play("click")
	_refresh_resume_box()
	_show_status("已忽略上次未完成的对局。", false)


func _on_resume_client_ignore_pressed() -> void:
	Net.discard_saved_client_session()
	Sfx.play("click")
	_refresh_resume_box()
	_show_status("已忽略上次未完成的对局。", false)


func _on_joined_lobby() -> void:
	_joining_deadline_ms = -1
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func _on_join_failed(message: String) -> void:
	_joining_deadline_ms = -1
	_cold_resume_wait = false
	_set_busy(false)
	_refresh_resume_box()
	_show_status(message, true)


func _on_game_started() -> void:
	_joining_deadline_ms = -1
	_cold_resume_wait = false
	get_tree().change_scene_to_file("res://scenes/game_table.tscn")


func _on_quit_pressed() -> void:
	get_tree().quit()
