extends RefCounted
## "我的战绩" overlay: lifetime stats, last-10 games and the achievement wall.
##
## Usage:
##   const ProfileOverlay = preload("res://scripts/profile_overlay.gd")
##   ProfileOverlay.show_overlay(self, Callable(self, "_on_profile_closed"))
##
## The overlay reads ProfileStore.get_stats() / get_achievements() when it is
## opened (a snapshot), uses the shared Kit theme, scrolls when needed and
## closes on Esc or the 关闭 button. `on_close` is called exactly once.

const Kit = preload("res://scripts/ui_kit.gd")
const ProfileStore = preload("res://scripts/profile_store.gd")


class ProfileLayer extends Control:
	## Root layer: closes the profile overlay when Esc is pressed.
	var on_escape: Callable = Callable()

	func _input(event: InputEvent) -> void:
		if not visible:
			return
		if event is InputEventKey:
			var key_event: InputEventKey = event
			if key_event.pressed and not key_event.echo and (key_event.keycode == KEY_ESCAPE or key_event.physical_keycode == KEY_ESCAPE):
				get_viewport().set_input_as_handled()
				if on_escape.is_valid():
					on_escape.call()


# ---------------------------------------------------------------------------
# Overlay
# ---------------------------------------------------------------------------

## Build and show the profile overlay over `host`. Returns the overlay layer.
static func show_overlay(host: Control, on_close: Callable = Callable()) -> Control:
	if host == null or not is_instance_valid(host):
		return null
	var existing: Node = host.get_node_or_null("ProfileOverlay")
	if existing != null:
		if not existing.is_queued_for_deletion() and existing is Control:
			(existing as Control).move_to_front()
			return existing as Control
		host.remove_child(existing)
		existing.queue_free()

	var stats: Dictionary = ProfileStore.get_stats()
	var achievements: Array = ProfileStore.get_achievements()
	var state: Dictionary = {"closed": false}

	var layer: ProfileLayer = ProfileLayer.new()
	layer.name = "ProfileOverlay"
	layer.theme = Kit.make_theme()
	layer.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.z_index = 110
	host.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.014, 0.009, 0.85)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var panel := Kit.make_panel(Kit.flat_style(Color(0.09, 0.065, 0.043, 0.99), Color("#9d7e48"), 2, 16, 28, 20))
	panel.custom_minimum_size = Vector2(1140, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)

	# Header.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	column.add_child(header)
	var title := Kit.make_title("我的战绩", 34)
	title.name = "ProfileTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var note := Kit.make_label("本地档案 · 只保存在这台电脑", 14, Kit.MUTED)
	note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(note)
	var subtitle := Kit.make_label("每一局结束后自动记录；成就会在达成时解锁并保留。", 16, Kit.MUTED, true)
	column.add_child(subtitle)

	# Scrollable content.
	var scroll := ScrollContainer.new()
	scroll.name = "ProfileScroll"
	scroll.custom_minimum_size = Vector2(0, 548)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var content := VBoxContainer.new()
	content.name = "ProfileContent"
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 10)
	scroll.add_child(content)

	_build_stats_section(content, stats)
	_build_recent_section(content, stats)
	_build_achievements_section(content, achievements)

	# Footer.
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	column.add_child(footer)
	var hint := Kit.make_label("按 Esc 或点“关闭”返回牌桌。记录只保存在本机，不会上传。", 14, Kit.MUTED)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(hint)
	var close_button := Kit.make_button("关闭", "primary")
	close_button.name = "ProfileCloseButton"
	close_button.custom_minimum_size = Vector2(180, 44)
	close_button.focus_mode = Control.FOCUS_ALL
	footer.add_child(close_button)

	var close_overlay := func() -> void:
		if bool(state.get("closed", false)):
			return
		state["closed"] = true
		if is_instance_valid(layer):
			layer.queue_free()
		if on_close.is_valid():
			on_close.call()
	layer.on_escape = close_overlay
	close_button.pressed.connect(close_overlay)
	close_button.call_deferred("grab_focus")
	return layer


# ---------------------------------------------------------------------------
# Sections
# ---------------------------------------------------------------------------

static func _section_heading(text: String, right_text: String = "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var label := Kit.make_label(text, 22, Kit.GOLD_BRIGHT)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	if not right_text.is_empty():
		var right_label := Kit.make_label(right_text, 14, Kit.MUTED)
		right_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(right_label)
	return row


static func _build_stats_section(content: VBoxContainer, stats: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.name = "ProfileStatsRow"
	row.add_theme_constant_override("separation", 10)
	content.add_child(row)
	row.add_child(_make_stat_card(str(int(stats.get("games_played", 0))), "总对局", Kit.GOLD_BRIGHT))
	row.add_child(_make_stat_card(str(int(stats.get("wins", 0))), "胜场", Kit.GOLD_BRIGHT))
	row.add_child(_make_stat_card(str(stats.get("win_rate_text", "0.0%")), "胜率", Kit.GREEN))
	row.add_child(_make_stat_card(str(int(stats.get("current_streak", 0))), "当前连胜", Kit.GOLD_BRIGHT))
	row.add_child(_make_stat_card(str(int(stats.get("best_streak", 0))), "最佳连胜", Kit.GOLD_BRIGHT))
	row.add_child(_make_stat_card(str(int(stats.get("best_total", 0))), "最高总分", Kit.GOLD_BRIGHT))

	var extra := Kit.make_label("累计总分 %d · 皇家对局 %d 局 · 已解锁成就 %d / %d" % [
		int(stats.get("total_score", 0)),
		int(stats.get("royal_games", 0)),
		int(stats.get("achievements_unlocked", 0)),
		int(stats.get("achievements_total", 0)),
	], 14, Kit.MUTED)
	extra.name = "ProfileSummaryLine"
	content.add_child(extra)
	content.add_child(Kit.make_spacer(2))


static func _make_stat_card(value_text: String, label_text: String, accent: Color) -> PanelContainer:
	var panel := Kit.make_panel(Kit.flat_style(Color(0.135, 0.098, 0.062, 0.94), Color(Kit.GOLD, 0.35), 1, 10, 10, 8))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	panel.add_child(column)
	var value_label := Kit.make_title(value_text, 30, accent)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(value_label)
	var name_label := Kit.make_label(label_text, 14, Kit.MUTED)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(name_label)
	return panel


static func _build_recent_section(content: VBoxContainer, stats: Dictionary) -> void:
	content.add_child(Kit.make_hsep())
	var recent: Array = stats.get("recent_games", []) as Array
	content.add_child(_section_heading("最近对局", "按时间倒序 · 最多保留 10 局"))
	if recent.is_empty():
		var empty_panel := Kit.make_panel(Kit.flat_style(Color(0.10, 0.074, 0.048, 0.82), Color("#3d2d1d"), 1, 9, 14, 12))
		var empty_label := Kit.make_label("还没有对局记录。打完一局后，这里会留下时间、模式、名次和总分。", 15, Kit.MUTED, true)
		empty_label.name = "ProfileRecentEmpty"
		empty_panel.add_child(empty_label)
		content.add_child(empty_panel)
		return

	var widths: Array = [150, 0, 60, 78, 70, 54]
	var titles: Array = ["时间", "模式", "人数", "名次", "总分", "结果"]
	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 10)
	header_row.custom_minimum_size = Vector2(0, 22)
	content.add_child(header_row)
	for index in range(titles.size()):
		var heading := Kit.make_label(str(titles[index]), 13, Kit.MUTED)
		if index == 1:
			heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			heading.custom_minimum_size = Vector2(float(widths[index]), 0)
			_set_cell_alignment(heading, index, titles.size())
		header_row.add_child(heading)

	for entry_value in recent:
		if not (entry_value is Dictionary):
			continue
		var entry: Dictionary = entry_value as Dictionary
		var won: bool = bool(entry.get("won", false))
		var row_panel := Kit.make_panel(Kit.flat_style(
			Color(0.20, 0.145, 0.075, 0.95) if won else Color(0.115, 0.084, 0.053, 0.92),
			Kit.GOLD if won else Color("#3d2d1d"), 1, 8, 12, 7))
		content.add_child(row_panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row_panel.add_child(row)

		var time_label := Kit.make_label(str(entry.get("time_text", "")), 14, Kit.MUTED)
		time_label.custom_minimum_size = Vector2(float(widths[0]), 0)
		row.add_child(time_label)

		var mode_col := VBoxContainer.new()
		mode_col.add_theme_constant_override("separation", 0)
		mode_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(mode_col)
		var mode_title := Kit.make_label(str(entry.get("mode", "标准")), 16, Kit.GOLD_BRIGHT if won else Kit.TEXT)
		mode_col.add_child(mode_title)
		var mode_detail := Kit.make_label(str(entry.get("mode_detail", "")), 12, Kit.MUTED)
		mode_detail.clip_text = true
		mode_col.add_child(mode_detail)

		var players_label := Kit.make_label("%d 人" % int(entry.get("player_count", 1)), 15, Kit.TEXT)
		players_label.custom_minimum_size = Vector2(float(widths[2]), 0)
		players_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(players_label)

		var rank_text: String = "第 %d 名" % int(entry.get("rank", 1))
		var rank_label := Kit.make_label(rank_text, 15, Kit.GOLD_BRIGHT if won else Kit.TEXT)
		rank_label.custom_minimum_size = Vector2(float(widths[3]), 0)
		rank_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(rank_label)

		var total_label := Kit.make_label(str(int(entry.get("total", 0))), 17, Kit.GOLD_BRIGHT if won else Kit.TEXT)
		total_label.custom_minimum_size = Vector2(float(widths[4]), 0)
		total_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(total_label)

		var result_label := Kit.make_label("胜" if won else "负", 16, Kit.GOLD_BRIGHT if won else Kit.MUTED)
		result_label.custom_minimum_size = Vector2(float(widths[5]), 0)
		result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(result_label)


static func _set_cell_alignment(label: Label, index: int, count: int) -> void:
	if index == 4:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	elif index >= 2 and index < count:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


static func _build_achievements_section(content: VBoxContainer, achievements: Array) -> void:
	content.add_child(Kit.make_hsep())
	var unlocked_count: int = 0
	for entry_value in achievements:
		if entry_value is Dictionary and bool((entry_value as Dictionary).get("unlocked", false)):
			unlocked_count += 1
	content.add_child(_section_heading("成就墙", "已解锁 %d / %d" % [unlocked_count, achievements.size()]))
	if achievements.is_empty():
		var empty_label := Kit.make_label("暂时没有可显示的成就。", 15, Kit.MUTED, true)
		content.add_child(empty_label)
		return
	var grid := GridContainer.new()
	grid.name = "ProfileAchievementsGrid"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 8)
	content.add_child(grid)
	for entry_value in achievements:
		if entry_value is Dictionary:
			grid.add_child(_make_achievement_card(entry_value as Dictionary))
	content.add_child(Kit.make_spacer(4))


static func _make_achievement_card(entry: Dictionary) -> PanelContainer:
	var unlocked: bool = bool(entry.get("unlocked", false))
	var accent: Color = Kit.GOLD_BRIGHT if unlocked else Kit.MUTED
	var panel := Kit.make_panel(Kit.flat_style(
		Color(0.16, 0.115, 0.067, 0.96) if unlocked else Color(0.095, 0.07, 0.047, 0.86),
		Kit.GOLD if unlocked else Color("#3b2d20"), 1, 10, 12, 9))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.tooltip_text = str(entry.get("description", ""))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	panel.add_child(row)

	var badge := Kit.make_panel(Kit.flat_style(
		Color(accent, 0.16 if unlocked else 0.07),
		Color(accent, 0.65 if unlocked else 0.28), 1, 8, 8, 6))
	badge.custom_minimum_size = Vector2(46, 46)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var glyph := Kit.make_label(str(entry.get("glyph", "★")), 24, accent)
	glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	glyph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	badge.add_child(glyph)
	row.add_child(badge)

	var text_col := VBoxContainer.new()
	text_col.add_theme_constant_override("separation", 2)
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text_col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	text_col.add_child(head)
	head.add_child(Kit.make_label(str(entry.get("name", "")), 18, Kit.GOLD_BRIGHT if unlocked else Kit.MUTED))
	var state_label := Kit.make_label("已解锁" if unlocked else "未解锁", 13, Kit.GREEN if unlocked else Color(Kit.MUTED, 0.75))
	state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(state_label)
	text_col.add_child(Kit.make_label(str(entry.get("description", "")), 14, Kit.TEXT if unlocked else Kit.MUTED, true))
	var unlocked_text: String = str(entry.get("unlocked_text", ""))
	if unlocked and not unlocked_text.is_empty():
		text_col.add_child(Kit.make_label("解锁于 " + unlocked_text, 12, Kit.GOLD_DIM))
	return panel
