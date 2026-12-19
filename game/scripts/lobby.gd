extends Control
## LAN room lobby. The host can start when 3–5 players are present.

const Kit = preload("res://scripts/ui_kit.gd")

var _player_list: VBoxContainer
var _count_label: Label
var _address_label: RichTextLabel
var _hint_label: Label
var _start_button: Button
var _leave_button: Button
var _copy_button: Button
var _status_label: Label
var _started := false
var _primary_address := ""
var _royal_check: CheckBox
var _hand7_check: CheckBox
var _remove10_check: CheckBox
var _quick_check: CheckBox
var _timeout_option: OptionButton
var _bot_difficulty_option: OptionButton
var _add_bot_button: Button
var _ready_button: Button
var _settings_hint_label: Label
var _bot_hint_label: Label
var _my_ready := false
const TIMEOUT_VALUES := [0, 30, 60, 90, 120]


func _ready() -> void:
	theme = Kit.make_theme()
	Kit.add_background(self, 0.46)
	_build()
	Net.lobby_updated.connect(_refresh)
	Net.game_started.connect(_on_game_started)
	var message := Net.consume_message()
	if not message.is_empty():
		_status_label.text = message
		_status_label.add_theme_color_override("font_color", Kit.GOLD)
	_refresh()
	if Net.game_active:
		call_deferred("_on_game_started")


func _build() -> void:
	# Keep the full lobby usable with five seats (and multiple LAN addresses):
	# the panel centers itself when it fits and becomes scrollable otherwise.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(scroll)
	var outer_margin := MarginContainer.new()
	outer_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer_margin.add_theme_constant_override("margin_left", 16)
	outer_margin.add_theme_constant_override("margin_right", 16)
	outer_margin.add_theme_constant_override("margin_top", 16)
	outer_margin.add_theme_constant_override("margin_bottom", 16)
	scroll.add_child(outer_margin)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer_margin.add_child(center)
	var panel := Kit.make_panel(Kit.flat_style(Color(0.075, 0.055, 0.036, 0.94), Color("#6b5135"), 2, 16, 32, 26))
	panel.custom_minimum_size = Vector2(860, 0)
	center.add_child(panel)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	panel.add_child(root)

	root.add_child(Kit.make_title("房间大厅", 44))
	var subtitle := Kit.make_label("3–5 人 · 朋友局域网局 · 房主开始后所有人进入牌桌", 16, Kit.MUTED)
	root.add_child(subtitle)
	root.add_child(Kit.make_hsep())

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 12)
	root.add_child(top_row)
	_count_label = Kit.make_label("", 22, Kit.GOLD_BRIGHT)
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(_count_label)
	_copy_button = Kit.make_button("复制房间地址", "ghost")
	_copy_button.custom_minimum_size = Vector2(150, 36)
	top_row.add_child(_copy_button)
	_copy_button.pressed.connect(_on_copy_pressed)

	_player_list = VBoxContainer.new()
	_player_list.add_theme_constant_override("separation", 8)
	_player_list.custom_minimum_size = Vector2(0, 210)
	root.add_child(_player_list)

	# Host-selectable game options (clients see the current values disabled).
	root.add_child(Kit.make_hsep())
	var settings_row := HFlowContainer.new()
	settings_row.add_theme_constant_override("h_separation", 14)
	settings_row.add_theme_constant_override("v_separation", 6)
	root.add_child(settings_row)
	var settings_title := Kit.make_label("规则选项", 18, Kit.GOLD_BRIGHT)
	settings_title.custom_minimum_size = Vector2(92, 0)
	settings_row.add_child(settings_title)
	_royal_check = CheckBox.new()
	_royal_check.text = "皇家货物"
	_royal_check.focus_mode = Control.FOCUS_NONE
	_royal_check.tooltip_text = "加入 7 种 12 张皇家货物（违禁品）；终局按卡面折算成对应合法货物争夺国王/王后。"
	settings_row.add_child(_royal_check)
	_royal_check.toggled.connect(_on_royal_toggled)
	_hand7_check = CheckBox.new()
	_hand7_check.text = "七张手牌"
	_hand7_check.focus_mode = Control.FOCUS_NONE
	_hand7_check.tooltip_text = "起手与补牌上限从 6 张增加到 7 张；市场阶段仍最多弃 5 张。"
	settings_row.add_child(_hand7_check)
	_hand7_check.toggled.connect(_on_hand7_toggled)
	_remove10_check = CheckBox.new()
	_remove10_check.text = "随机移除 10 张"
	_remove10_check.focus_mode = Control.FOCUS_NONE
	_remove10_check.tooltip_text = "开局洗牌后随机拿走 10 张牌且不公开，没人知道完整牌库。"
	settings_row.add_child(_remove10_check)
	_remove10_check.toggled.connect(_on_remove10_toggled)
	_quick_check = CheckBox.new()
	_quick_check.text = "快速局"
	_quick_check.focus_mode = Control.FOCUS_NONE
	_quick_check.tooltip_text = "每人只当 1 次关长：3/4/5 人 = 3/4/5 轮。适合时间短的局，仍按正常规则计分。"
	settings_row.add_child(_quick_check)
	_quick_check.toggled.connect(_on_quick_toggled)
	var timeout_label := Kit.make_label("行动限时", 16, Kit.MUTED)
	settings_row.add_child(timeout_label)
	_timeout_option = OptionButton.new()
	_timeout_option.focus_mode = Control.FOCUS_NONE
	for label in ["关闭", "30 秒", "60 秒", "90 秒", "120 秒"]:
		_timeout_option.add_item(label)
	_timeout_option.custom_minimum_size = Vector2(110, 0)
	settings_row.add_child(_timeout_option)
	_timeout_option.item_selected.connect(_on_timeout_selected)
	_settings_hint_label = Kit.make_label("", 14, Kit.MUTED, true)
	root.add_child(_settings_hint_label)

	var bot_row := HBoxContainer.new()
	bot_row.add_theme_constant_override("separation", 10)
	root.add_child(bot_row)
	var bot_title := Kit.make_label("电脑玩家", 18, Kit.GOLD_BRIGHT)
	bot_title.custom_minimum_size = Vector2(92, 0)
	bot_row.add_child(bot_title)
	_bot_difficulty_option = OptionButton.new()
	_bot_difficulty_option.focus_mode = Control.FOCUS_NONE
	for label in Net.BOT_DIFFICULTY_NAMES:
		_bot_difficulty_option.add_item(label)
	_bot_difficulty_option.selected = 1
	bot_row.add_child(_bot_difficulty_option)
	_add_bot_button = Kit.make_button("添加电脑玩家", "normal")
	_add_bot_button.custom_minimum_size = Vector2(190, 38)
	bot_row.add_child(_add_bot_button)
	_add_bot_button.pressed.connect(_on_add_bot_pressed)
	_bot_hint_label = Kit.make_label("", 14, Kit.MUTED, true)
	_bot_hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bot_row.add_child(_bot_hint_label)

	_address_label = RichTextLabel.new()
	_address_label.bbcode_enabled = true
	_address_label.fit_content = true
	_address_label.scroll_active = false
	_address_label.custom_minimum_size = Vector2(0, 74)
	_address_label.add_theme_font_size_override("normal_font_size", 17)
	root.add_child(_address_label)

	_hint_label = Kit.make_label("", 16, Kit.MUTED, true)
	_hint_label.custom_minimum_size = Vector2(0, 34)
	root.add_child(_hint_label)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	root.add_child(buttons)
	_start_button = Kit.make_button("开始游戏", "primary")
	_start_button.custom_minimum_size = Vector2(260, 48)
	buttons.add_child(_start_button)
	_start_button.pressed.connect(_on_start_pressed)
	_ready_button = Kit.make_button("准备", "primary")
	_ready_button.custom_minimum_size = Vector2(220, 48)
	_ready_button.visible = false
	buttons.add_child(_ready_button)
	_ready_button.pressed.connect(_on_ready_pressed)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(spacer)
	_leave_button = Kit.make_button("离开房间", "ghost")
	buttons.add_child(_leave_button)
	_leave_button.pressed.connect(_on_leave_pressed)

	_status_label = Kit.make_label("", 16, Kit.RED, true)
	_status_label.custom_minimum_size = Vector2(0, 24)
	root.add_child(_status_label)


func _refresh() -> void:
	if not is_instance_valid(_player_list):
		return
	Kit.clear_children(_player_list)
	var players: Array = Net.lobby_players
	var count := players.size()
	var bot_count := 0
	for entry in players:
		if bool(entry.get("is_bot", false)):
			bot_count += 1
	_count_label.text = "玩家  %d / 5" % count + ("（含 %d 个电脑）" % bot_count if bot_count > 0 else "")
	for index in range(count):
		_player_list.add_child(_make_player_row(index, players[index]))
	var host_mode: bool = Net.is_host
	_start_button.visible = host_mode
	_ready_button.visible = not host_mode and Net.my_index >= 0
	_copy_button.visible = host_mode
	_my_ready = false
	if Net.my_index >= 0 and Net.my_index < players.size():
		_my_ready = bool(players[Net.my_index].get("ready", false))
	_ready_button.text = "取消准备" if _my_ready else "准备"
	_ready_button.disabled = count < 2 or count > Net.MAX_PLAYERS
	var all_ready: bool = Net.all_humans_ready()
	_start_button.disabled = _started or count < Net.MIN_PLAYERS or count > Net.MAX_PLAYERS or not all_ready
	_sync_options_controls()
	if host_mode:
		if count < Net.MIN_PLAYERS:
			_hint_label.text = "至少需要 3 名玩家（可以包含电脑）。人齐后点击“开始游戏”。"
		elif not all_ready:
			_hint_label.text = "等待真人玩家准备：%s。" % "、".join(_unready_names())
		else:
			_hint_label.text = "全员已准备，可以开始游戏。"
		var addresses: Array = Net.local_ipv4_addresses()
		_primary_address = ""
		if not addresses.is_empty():
			_primary_address = "%s:%d" % [addresses[0], Net.port]
		var lines: Array = []
		lines.append("[color=#d7aa55]你的局域网地址（告诉朋友）[/color]")
		if addresses.is_empty():
			lines.append("[color=#b7a383]没有找到局域网地址；仅本机测试可用 127.0.0.1:%d[/color]" % Net.port)
		else:
			for address in addresses:
				lines.append("[color=#f2e6ce]%s:%d[/color]" % [address, Net.port])
		_address_label.text = "\n".join(lines)
		_copy_button.disabled = _primary_address.is_empty()
		_copy_button.visible = not _primary_address.is_empty()
	else:
		if _my_ready:
			_hint_label.text = "你已准备，等待房主开始游戏…"
		else:
			_hint_label.text = "点击“准备”，然后等待房主开始游戏。"
		_address_label.text = "[color=#d7aa55]已连接到[/color] [color=#f2e6ce]%s:%d[/color]" % [Net.host_ip, Net.port]


func _unready_names() -> Array:
	var names: Array = []
	for index in range(Net.lobby_players.size()):
		if index == 0 or Net.is_bot_player(index):
			continue
		if not bool(Net.lobby_players[index].get("ready", false)):
			names.append(str(Net.lobby_players[index].get("name", "玩家")))
	return names


func _sync_options_controls() -> void:
	if _royal_check == null:
		return
	var options: Dictionary = Net.game_options
	_royal_check.set_pressed_no_signal(bool(options.get("use_royal_goods", false)))
	_hand7_check.set_pressed_no_signal(int(options.get("hand_size", 6)) == 7)
	_remove10_check.set_pressed_no_signal(int(options.get("remove_random", 0)) == 10)
	_quick_check.set_pressed_no_signal(bool(options.get("quick_game", false)))
	var timeout := int(options.get("turn_timeout", 0))
	var timeout_index := TIMEOUT_VALUES.find(timeout)
	if timeout_index < 0:
		timeout_index = 0
	_timeout_option.select(timeout_index)
	var host_mode := Net.is_host
	for control in [_royal_check, _hand7_check, _remove10_check, _quick_check, _timeout_option]:
		control.disabled = not host_mode
	_add_bot_button.visible = host_mode
	_add_bot_button.disabled = Net.lobby_players.size() >= Net.MAX_PLAYERS
	_bot_difficulty_option.disabled = not host_mode
	var enabled: Array = []
	if bool(options.get("use_royal_goods", false)):
		enabled.append("皇家货物")
	if int(options.get("hand_size", 6)) == 7:
		enabled.append("七张手牌")
	if int(options.get("remove_random", 0)) == 10:
		enabled.append("随机移除 10 张")
	if bool(options.get("quick_game", false)):
		enabled.append("快速局")
	if timeout > 0:
		enabled.append("行动限时 %d 秒" % timeout)
	var active_text := "、".join(enabled) if not enabled.is_empty() else "基础版规则"
	var password_note := ""
	if Net.has_method("has_room_password") and Net.has_room_password():
		password_note = " 房门密码：已设置。"
	_settings_hint_label.text = "本局：%s。%s%s" % [active_text, ("仅房主可修改。" if not host_mode else "可自由组合；开局后不可更改。"), password_note]
	if host_mode:
		_bot_hint_label.text = "电脑玩家由房主本地运行，使用各自视角决策（不会偷看牌）。" if Net.lobby_players.size() < Net.MAX_PLAYERS else "人数已满，无法再添加。"
	else:
		_bot_hint_label.text = "电脑玩家由房主添加。"


func _set_option(key: String, value: Variant) -> void:
	var error := Net.set_game_option(key, value)
	if not error.is_empty():
		_show_status(error, true)
	else:
		_show_status("", false)


func _show_status(message: String, is_error: bool) -> void:
	_status_label.text = message
	_status_label.add_theme_color_override("font_color", Kit.RED if is_error else Kit.MUTED)


func _on_royal_toggled(pressed: bool) -> void:
	_set_option("use_royal_goods", pressed)


func _on_hand7_toggled(pressed: bool) -> void:
	_set_option("hand_size", 7 if pressed else 6)


func _on_remove10_toggled(pressed: bool) -> void:
	_set_option("remove_random", 10 if pressed else 0)


func _on_quick_toggled(pressed: bool) -> void:
	_set_option("quick_game", pressed)


func _on_timeout_selected(index: int) -> void:
	if index >= 0 and index < TIMEOUT_VALUES.size():
		_set_option("turn_timeout", TIMEOUT_VALUES[index])


func _on_add_bot_pressed() -> void:
	var difficulty := _bot_difficulty_option.selected
	var error := Net.add_bot(difficulty)
	if not error.is_empty():
		_show_status(error, true)
	else:
		_show_status("", false)


func _on_remove_bot(index: int) -> void:
	var error := Net.remove_bot(index)
	if not error.is_empty():
		_show_status(error, true)


func _on_kick_player(index: int) -> void:
	var error := Net.kick_player(index)
	if not error.is_empty():
		_show_status(error, true)
	else:
		_show_status("", false)


func _on_ready_pressed() -> void:
	var error := Net.set_ready(not _my_ready)
	if not error.is_empty():
		_show_status(error, true)


func _make_player_row(index: int, entry: Dictionary) -> PanelContainer:
	var is_room_host := index == 0
	var is_bot := bool(entry.get("is_bot", false))
	var is_you := index == Net.my_index
	var style := Kit.flat_style(
		Color(0.15, 0.105, 0.07, 0.9) if not is_you else Color(0.2, 0.14, 0.08, 0.95),
		Kit.GOLD if is_you else Color("#4d3b28"), 2 if is_you else 1, 8, 14, 9)
	var row := Kit.make_panel(style)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 12)
	row.add_child(line)
	var number := Kit.make_label("%d" % (index + 1), 17, Kit.GOLD_DIM)
	number.custom_minimum_size = Vector2(28, 0)
	line.add_child(number)
	var name_label := Kit.make_label(str(entry.get("name", "玩家")), 22, Kit.TEXT)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(name_label)
	if is_room_host:
		var host_tag := Kit.make_label("房主", 15, Kit.GOLD_BRIGHT)
		line.add_child(host_tag)
	if is_bot:
		var difficulty := clampi(int(entry.get("bot_difficulty", 1)), 0, 5)
		line.add_child(Kit.make_label("电脑", 15, Kit.BLUE))
		line.add_child(Kit.make_label(Net.BOT_DIFFICULTY_NAMES[difficulty], 14, Kit.MUTED))
	if is_you:
		var you_tag := Kit.make_label("你", 15, Kit.BLUE)
		line.add_child(you_tag)
	if is_bot:
		if Net.is_host:
			var remove_button := Kit.make_button("移除", "ghost")
			remove_button.custom_minimum_size = Vector2(70, 30)
			remove_button.pressed.connect(_on_remove_bot.bind(index))
			line.add_child(remove_button)
		line.add_child(Kit.make_label("已就绪", 14, Kit.GREEN))
	else:
		line.add_child(Kit.make_label("已连接", 14, Kit.GREEN))
		var ready := bool(entry.get("ready", false))
		line.add_child(Kit.make_label("已准备" if ready else "未准备", 14, Kit.GREEN if ready else Kit.GOLD_DIM))
		if Net.is_host and not is_room_host:
			var kick_button := Kit.make_button("移出", "ghost")
			kick_button.custom_minimum_size = Vector2(70, 30)
			kick_button.pressed.connect(_on_kick_player.bind(index))
			line.add_child(kick_button)
	return row


func _on_copy_pressed() -> void:
	if _primary_address.is_empty():
		return
	DisplayServer.clipboard_set(_primary_address)
	_show_status("已复制房间地址：" + _primary_address, false)
	_status_label.add_theme_color_override("font_color", Kit.GREEN)


func _on_start_pressed() -> void:
	if _started:
		return
	var error := Net.start_game()
	if not error.is_empty():
		_show_status(error, true)
		return
	_started = true
	_start_button.disabled = true
	_show_status("正在进入牌桌…", false)


func _on_game_started() -> void:
	_started = true
	get_tree().change_scene_to_file("res://scenes/game_table.tscn")


func _on_leave_pressed() -> void:
	Net.leave_session()
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
