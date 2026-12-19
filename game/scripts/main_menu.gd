extends Control
## Title screen: create a LAN room or join one by IP.

const Kit = preload("res://scripts/ui_kit.gd")
const RulesReference = preload("res://scripts/rules_reference.gd")

var _name_edit: LineEdit
var _port_spin: SpinBox
var _address_edit: LineEdit
var _host_button: Button
var _join_button: Button
var _status_label: Label
var _quit_button: Button
var _joining_deadline_ms := -1
var _fps_option: OptionButton
var _fullscreen_check: CheckBox
var _display_hint: Label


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


func _process(_delta: float) -> void:
	if _joining_deadline_ms > 0 and Time.get_ticks_msec() > _joining_deadline_ms:
		_joining_deadline_ms = -1
		if Net.is_client:
			Net.leave_session()
			_set_busy(false)
			_show_status("连接超时：请确认房主的 IP、端口和防火墙设置。", true)


func _build() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 48)
	margin.add_theme_constant_override("margin_right", 48)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 24)
	add_child(margin)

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
	left.add_child(_make_bullet("3–5 人，轮流担任关长"))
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
	form.add_theme_constant_override("separation", 12)
	connection_panel.add_child(form)

	form.add_child(Kit.make_label("准备进入诺丁汉", 28, Kit.GOLD_BRIGHT))
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 10)
	form.add_child(name_row)
	var name_label := Kit.make_label("昵称", 17, Kit.MUTED)
	name_label.custom_minimum_size = Vector2(58, 0)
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
	port_label.custom_minimum_size = Vector2(58, 0)
	port_row.add_child(port_label)
	_port_spin = SpinBox.new()
	_port_spin.min_value = 1024
	_port_spin.max_value = 65535
	_port_spin.value = Net.DEFAULT_PORT
	_port_spin.step = 1
	_port_spin.custom_minimum_size = Vector2(150, 0)
	port_row.add_child(_port_spin)
	port_row.add_child(Kit.make_label("房主和所有玩家必须使用同一个端口", 14, Kit.MUTED))

	form.add_child(Kit.make_hsep())
	form.add_child(Kit.make_label("创建房间", 23, Kit.GOLD_BRIGHT))
	form.add_child(Kit.make_label("你当房主。创建后把大厅里显示的局域网地址告诉朋友。", 15, Kit.MUTED, true))
	_host_button = Kit.make_button("创建房间", "primary")
	form.add_child(_host_button)
	_host_button.pressed.connect(_on_host_pressed)

	form.add_child(Kit.make_hsep())
	form.add_child(Kit.make_label("加入房间", 23, Kit.GOLD_BRIGHT))
	form.add_child(Kit.make_label("输入房主大厅里显示的 IP 地址。", 15, Kit.MUTED, true))
	_address_edit = LineEdit.new()
	_address_edit.placeholder_text = "例如 192.168.1.20"
	form.add_child(_address_edit)
	_join_button = Kit.make_button("加入房间")
	form.add_child(_join_button)
	_join_button.pressed.connect(_on_join_pressed)

	_status_label = Kit.make_label("", 16, Kit.MUTED, true)
	_status_label.custom_minimum_size = Vector2(0, 44)
	form.add_child(_status_label)

	# Display / frame-rate settings.
	form.add_child(Kit.make_hsep())
	var display_row := HBoxContainer.new()
	display_row.add_theme_constant_override("separation", 10)
	form.add_child(display_row)
	var display_label := Kit.make_label("画面 / 帧率", 16, Kit.MUTED)
	display_label.custom_minimum_size = Vector2(86, 0)
	display_row.add_child(display_label)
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
	form.add_child(_display_hint)

	# Footer.
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)
	var footer_note := Kit.make_label("私人同人 · 不使用任何官方美术素材", 14, Kit.MUTED)
	footer_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_note)
	var rules_button := Kit.make_button("玩法速查", "ghost")
	footer.add_child(rules_button)
	rules_button.pressed.connect(_on_rules_pressed)
	_quit_button = Kit.make_button("退出游戏", "ghost")
	footer.add_child(_quit_button)
	_quit_button.pressed.connect(_on_quit_pressed)
	call_deferred("_focus_name_edit")


func _focus_name_edit() -> void:
	if is_inside_tree() and _name_edit != null and is_instance_valid(_name_edit):
		_name_edit.grab_focus()


func _make_bullet(text: String) -> Label:
	var label := Kit.make_label("◆  " + text, 18, Kit.TEXT, true)
	label.add_theme_color_override("font_color", Kit.PARCHMENT)
	return label


func _make_card_fan() -> Control:
	var fan := Control.new()
	fan.custom_minimum_size = Vector2(560, 270)
	fan.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var specs := [
		{"type": 5, "pos": Vector2(40, 38), "rot": -0.19, "size": Vector2(164, 230)},
		{"type": 0, "pos": Vector2(350, 38), "rot": 0.19, "size": Vector2(164, 230)},
		{"type": 1, "pos": Vector2(195, 10), "rot": 0.0, "size": Vector2(176, 246)},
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
	_port_spin.editable = not busy


func _sync_display_controls() -> void:
	if _fps_option == null:
		return
	var index := DisplayOptions.FPS_MODES.find(DisplayOptions.fps_mode)
	if index >= 0:
		_fps_option.select(index)
	_fullscreen_check.set_pressed_no_signal(DisplayOptions.fullscreen)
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


func _on_rules_pressed() -> void:
	if has_node("RulesOverlay"):
		return
	RulesReference.show_overlay(self, {})


func _on_host_pressed() -> void:
	_set_busy(true)
	_show_status("正在创建房间…", false)
	var error := Net.host_game(_name_edit.text, int(_port_spin.value))
	if not error.is_empty():
		_set_busy(false)
		_show_status(error, true)
		return
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func _on_join_pressed() -> void:
	_set_busy(true)
	_show_status("正在连接房主…", false)
	var error := Net.join_game(_address_edit.text, int(_port_spin.value), _name_edit.text)
	if not error.is_empty():
		_set_busy(false)
		_show_status(error, true)
		return
	_joining_deadline_ms = Time.get_ticks_msec() + 8000


func _on_joined_lobby() -> void:
	_joining_deadline_ms = -1
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func _on_join_failed(message: String) -> void:
	_joining_deadline_ms = -1
	_set_busy(false)
	_show_status(message, true)


func _on_game_started() -> void:
	_joining_deadline_ms = -1
	get_tree().change_scene_to_file("res://scenes/game_table.tscn")


func _on_quit_pressed() -> void:
	get_tree().quit()
