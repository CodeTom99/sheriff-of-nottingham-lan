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
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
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
	_count_label.text = "玩家  %d / 5" % count
	for index in range(count):
		_player_list.add_child(_make_player_row(index, players[index]))
	var host_mode: bool = Net.is_host
	_start_button.visible = host_mode
	_copy_button.visible = host_mode
	_start_button.disabled = count < Net.MIN_PLAYERS or count > Net.MAX_PLAYERS
	if host_mode:
		_hint_label.text = "至少需要 3 名玩家。人齐后点击“开始游戏”。" if count < Net.MIN_PLAYERS else "人数已满足，可以开始游戏。"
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
		_hint_label.text = "等待房主开始游戏…"
		_address_label.text = "[color=#d7aa55]已连接到[/color] [color=#f2e6ce]%s:%d[/color]" % [Net.host_ip, Net.port]


func _make_player_row(index: int, entry: Dictionary) -> PanelContainer:
	var is_host := int(entry.get("peer_id", 0)) == 1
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
	if is_host:
		var host_tag := Kit.make_label("房主", 15, Kit.GOLD_BRIGHT)
		line.add_child(host_tag)
	if is_you:
		var you_tag := Kit.make_label("你", 15, Kit.BLUE)
		line.add_child(you_tag)
	line.add_child(Kit.make_label("已连接", 14, Kit.GREEN))
	return row


func _on_copy_pressed() -> void:
	if _primary_address.is_empty():
		return
	DisplayServer.clipboard_set(_primary_address)
	_status_label.text = "已复制房间地址：" + _primary_address
	_status_label.add_theme_color_override("font_color", Kit.GREEN)


func _on_start_pressed() -> void:
	if _started:
		return
	var error := Net.start_game()
	if not error.is_empty():
		_status_label.text = error
		_status_label.add_theme_color_override("font_color", Kit.RED)
		return
	_started = true
	_start_button.disabled = true
	_status_label.text = "正在进入牌桌…"
	_status_label.add_theme_color_override("font_color", Kit.MUTED)


func _on_game_started() -> void:
	_started = true
	get_tree().change_scene_to_file("res://scenes/game_table.tscn")


func _on_leave_pressed() -> void:
	Net.leave_session()
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
