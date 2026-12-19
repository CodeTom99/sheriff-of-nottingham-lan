extends RefCounted
## Page-by-page first-time tutorial overlay ("新手教学").
##
## Usage:
##   const TutorialOverlay = preload("res://scripts/tutorial_overlay.gd")
##   TutorialOverlay.show_overlay(self, Callable(self, "_on_tutorial_closed"))
##
## Optional first-run helpers: should_auto_show() / mark_seen() / reset_seen()
## (persisted in user://tutorial_seen.cfg). Closing the overlay — 跳过, 关闭,
## 开始游戏 or Esc — marks it as seen.
##
## The overlay is self-contained (sets its own Kit theme), scrolls inside a
## fixed-size panel and closes on Esc, 跳过, 关闭, or 开始游戏 on the last page.

const Kit = preload("res://scripts/ui_kit.gd")

const SEEN_PATH := "user://tutorial_seen.cfg"
const SEEN_SECTION := "tutorial"
const TUTORIAL_VERSION := 1
const PAGE_COUNT_TEXT := "%d / %d"

static var _seen_path: String = SEEN_PATH

## Nine short pages. Each page has a title, a one-line lead and a visual
## builder ("kind"); the builder reads the remaining keys from the page.
const PAGES := [
	{
		"id": "goal",
		"kicker": "欢迎来到诺丁汉 · 你的目标",
		"title": "带着最多的财富进城",
		"lead": "你是商人，也会轮流当关长。所有轮次结束后，总资产最多的人获胜。",
		"kind": "goal",
		"pillars": [
			{"glyph": "金", "name": "金币", "line": "起手 50 金", "desc": "贿赂、罚款、赔偿都用金币结算；剩下的金币终局照常计分。"},
			{"glyph": "货", "name": "货物", "line": "摊位上的牌 = 资产", "desc": "合法货物公开进摊位；违禁品和皇家货物要面朝下藏好。"},
			{"glyph": "冠", "name": "国王 / 王后", "line": "最多的货物拿奖励", "desc": "苹果、奶酪、面包、鸡肉各有国王奖与王后奖。"},
		],
		"formula": ["金币", "摊位货物面值", "国王 / 王后奖励", "总分最高者胜"],
		"note": "3–5 人一桌：你既是商人，也会轮流当关长。当关长时，你要决定放行还是开袋检查。",
	},
	{
		"id": "flow",
		"kicker": "一回合怎么走 · 五个阶段",
		"title": "市场 → 装袋 → 申报 → 检查 → 回合结束",
		"lead": "屏幕顶部会提示当前阶段，行动区的按钮也会跟着变。跟着走就不会乱。",
		"kind": "flow",
		"steps": [
			{"num": "1", "name": "市场", "tag": "弃牌 → 补牌", "desc": "从关长左边开始，每人可弃掉最多 5 张手牌，再从弃牌堆（必须先拿）和牌堆补回手牌上限。"},
			{"num": "2", "name": "装袋", "tag": "秘密放 1–5 张", "desc": "所有人同时把 1–5 张手牌放进自己的袋子。封袋后不能更改。"},
			{"num": "3", "name": "申报", "tag": "种类 + 数量", "desc": "从关长左边开始，申报一种合法货物，数量必须等于袋中卡片数（1–5）。种类可以说谎。"},
			{"num": "4", "name": "检查", "tag": "关长决定", "desc": "关长逐一处理袋子：接受贿赂、直接放行，或开袋检查。"},
			{"num": "5", "name": "回合结束", "tag": "补牌 · 换关长", "desc": "关长完成结算，所有人补牌；轮到下一位关长。3 人局每人当 3 次关长，4–5 人局每人当 2 次。"},
		],
		"note": "不知道现在该做什么？先看顶部阶段提示；如果阶段卡住，可能正在等待别人行动。",
	},
	{
		"id": "declare",
		"kicker": "装袋与申报 · 可以撒谎",
		"title": "袋里放什么你决定，嘴上报什么可以不一样",
		"lead": "申报的数量必须等于袋中卡片总数（1–5）；但货物的种类可以撒谎。皇家货物不能申报。",
		"kind": "declare",
		"bag": [{"type": 0, "count": 2}, {"type": 5, "count": 1}],
		"declared": {"type": 0, "count": 3},
		"bag_caption": "袋中实际（只有你看到）",
		"declared_caption": "公开申报（所有人看到）",
		"bullets": [
			"申报数量 = 袋中卡片总数（1–5）；数量对不上就是违规申报。",
			"可以谎报种类：把蜜酒说成苹果，只要数量对得上就能报。",
			"皇家货物（青苹果、金苹果等）不能申报，只能偷偷夹带。",
			"被检查时，与申报相符的货物保留，其余全部没收并交罚款。",
		],
		"note": "例：袋里 2 张苹果 + 1 张蜜酒，申报「苹果 ×3」。数量合法，但种类在撒谎——被查到就要没收蜜酒并交 4 金罚款。",
	},
	{
		"id": "inspect",
		"kicker": "检查结果 · 关长开袋之后",
		"title": "放行、诚实被查、说谎被查：三种结局",
		"lead": "关长可以接受贿赂放行，也可以拒绝并开袋检查。检查结果完全按你的申报来判定。",
		"kind": "inspect",
		"outcomes": [
			{"tag": "放行（未检查）", "accent": "gold", "heading": "关长收下贿赂或直接放行",
				"bullets": ["合法货物公开进摊位。", "违禁品 / 皇家货物只公开数量，保持面朝下保密。"]},
			{"tag": "被查 · 完全诚实", "accent": "green", "heading": "申报 100% 属实",
				"bullets": ["货物全部进入摊位。", "关长按每张合法货物的罚金赔给你。"]},
			{"tag": "被查 · 说谎", "accent": "red", "heading": "有与申报不符的货物",
				"bullets": ["与申报相符的货物保留。", "其余全部没收（合法与违禁一样）。", "按被没收卡牌的罚金向关长交款。"]},
		],
		"note": "记住：开袋检查时，申报什么就留下什么；没申报的都要交罚款。诚实被查是赚的——关长要赔你罚金。",
	},
	{
		"id": "offer",
		"kicker": "贿赂与正式报价 · 和关长谈一笔",
		"title": "可以用金币、摊位货物或承诺袋中货物出价",
		"lead": "轮到你被关长处理时，可以正式报价。所有正式报价都会公开显示在牌桌上。",
		"kind": "offer",
		"kinds": [
			{"glyph": "金", "name": "金币贿赂", "desc": "从手头金币出价；关长接受后直接收下。"},
			{"glyph": "货", "name": "摊位货物", "desc": "立即交货；关长收下后放进他的摊位。"},
			{"glyph": "袋", "name": "承诺袋中货物", "desc": "可以虚报；袋里没有的不用付，只有确实存在才需要支付。"},
		],
		"flow": ["你提交正式报价", "报价公开显示", "关长：接受并放行 / 拒绝并检查"],
		"bullets": [
			"关长接受报价后，不能再检查你的袋子；拒绝后可以开袋。",
			"关长也可以不等报价，直接放行或检查。",
		],
		"warn": "不能用手牌贿赂；口头承诺不具约束力，只有正式报价有记录。",
		"note": "小提示：袋中承诺是空头支票也没关系——但只有袋里确实有的货物才会真的付给关长。",
	},
	{
		"id": "debt",
		"kicker": "金币不够时 · 抵债流程",
		"title": "欠债先交货：合法 → 违禁 → 剩余免除",
		"lead": "交罚款或赔偿时金币不够，系统会弹出抵债窗口，让你选择要交出的摊位货物。",
		"kind": "debt",
		"example": ["欠款 12 金", "先交合法货物 8 金", "再交违禁品 4 金", "账清"],
		"steps": [
			{"num": "1", "name": "先交合法货物", "desc": "用摊位上的合法货物抵债，价值达到欠款即可，不找零。"},
			{"num": "2", "name": "再交违禁品", "desc": "合法货物不够时，必须再交出违禁品补足差额（皇家货物也算违禁品）。"},
			{"num": "3", "name": "仍不足则免除", "desc": "全部货物交出仍不够，剩余债务自动免除。"},
			{"num": "4", "name": "货物归债主", "desc": "收到货物的一方把它们放进自己的摊位，终局照常计分。"},
		],
		"note": "选择抵债货物时别只看面值：送出去的合法货物也可能让对手拿到国王 / 王后奖励。",
	},
	{
		"id": "scoring",
		"kicker": "终局计分 · 国王与王后",
		"title": "总分 = 金币 + 摊位货物面值 + 国王 / 王后奖励",
		"lead": "所有轮次结束后摊位全部公开，逐项计分。总分最高者获胜；同分时按顺序比较。",
		"kind": "scoring",
		"formula": ["金币", "摊位货物面值", "国王 / 王后奖励", "总分最高者胜"],
		"bonus_headers": ["货物", "国王奖", "王后奖"],
		"bonus_rows": [["苹果", "20", "10"], ["奶酪", "15", "10"], ["面包", "15", "10"], ["鸡肉", "10", "5"]],
		"tiebreak": ["先比总分 → 相同比合法货物张数", "再相同 → 比违禁品张数（皇家货物算违禁品）"],
		"bullets": [
			"国王并列：国王 + 王后奖励合计，由并列者平分（向下取整），不再发王后奖。",
			"王后并列：王后奖励由并列者平分（向下取整）。",
			"合法货物：苹果、奶酪、面包、鸡肉；其余都是违禁品（含皇家）。",
		],
		"note": "国王 / 王后按货物「数量」争夺，不是按面值；Royal 货物按「计为」的数量计入。",
	},
	{
		"id": "royal",
		"kicker": "可选规则 · 皇家货物 Royal Goods",
		"title": "Royal Goods：更值钱，也更危险",
		"lead": "房主可在开局前开启皇家货物：7 种共 12 张。它们属于违禁品，不能申报；被查获按卡面罚金交罚款。",
		"kind": "royal",
		"headers": ["皇家货物", "面值", "罚金", "终局计为"],
		"rows": [
			["青苹果", "4 金", "3 金", "2 苹果"],
			["金苹果", "6 金", "4 金", "3 苹果"],
			["古达奶酪", "6 金", "4 金", "2 奶酪"],
			["蓝纹奶酪", "9 金", "5 金", "3 奶酪"],
			["黑麦面包", "6 金", "4 金", "2 面包"],
			["裸麦面包", "9 金", "5 金", "3 面包"],
			["皇家公鸡", "8 金", "4 金", "2 鸡肉"],
		],
		"bullets": [
			"终局按「终局计为」参与国王 / 王后争夺；但平手时不算合法货物张数，仍计入违禁品张数。",
			"和普通违禁品一样走私、被没收、交罚款，也可以用来贿赂或抵债。",
			"3 人局开局会随机移除 6 张皇家货物。",
		],
		"note": "没有开启皇家货物时，本页可忽略——它只是可选扩展规则。",
	},
	{
		"id": "controls",
		"kicker": "操作与快捷键 · 准备上桌",
		"title": "第一次上桌？记住这几件事",
		"lead": "界面按钮会随阶段变化；不确定时先看顶部阶段提示，再点“规则”查完整速查。",
		"kind": "controls",
		"controls": [
			{"key": "点击手牌", "text": "选中 / 取消；按行动区按钮确认。"},
			{"key": "按住 V", "text": "与朋友语音（建议戴耳机）；也可按住屏幕“按住说话”。"},
			{"key": "出价 / 修改报价", "text": "轮到你被处理时，在行动区提交正式报价。"},
			{"key": "规则", "text": "右上角“规则”随时看玩法速查。"},
			{"key": "F11", "text": "切换全屏；主菜单可调帧率。"},
			{"key": "静音 / 收听", "text": "牌桌角落按钮可静音自己或关闭收听。"},
		],
		"note": "准备好了吗？点「开始游戏」上桌吧！祝你满载而归。",
	},
]


class TutorialLayer extends Control:
	## Root layer: closes the tutorial when Esc is pressed.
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
# Optional first-run bookkeeping
# ---------------------------------------------------------------------------

static func set_seen_path(path: String) -> void:
	_seen_path = path if not path.is_empty() else SEEN_PATH


static func seen_path() -> String:
	return _seen_path


static func has_seen() -> bool:
	var config := ConfigFile.new()
	if config.load(_seen_path) != OK:
		return false
	if not bool(config.get_value(SEEN_SECTION, "seen", false)):
		return false
	return int(config.get_value(SEEN_SECTION, "version", 0)) >= TUTORIAL_VERSION


static func should_auto_show() -> bool:
	return not has_seen()


static func mark_seen() -> void:
	var config := ConfigFile.new()
	config.load(_seen_path)
	config.set_value(SEEN_SECTION, "seen", true)
	config.set_value(SEEN_SECTION, "version", TUTORIAL_VERSION)
	config.save(_seen_path)


static func reset_seen() -> void:
	var config := ConfigFile.new()
	config.load(_seen_path)
	config.set_value(SEEN_SECTION, "seen", false)
	config.set_value(SEEN_SECTION, "version", 0)
	config.save(_seen_path)


static func page_count() -> int:
	return PAGES.size()


# ---------------------------------------------------------------------------
# Overlay
# ---------------------------------------------------------------------------

## Build and show the tutorial over `host`. Returns the overlay layer.
## `on_close` is called exactly once when the overlay is dismissed (any path).
static func show_overlay(host: Control, on_close: Callable = Callable()) -> Control:
	if host == null or not is_instance_valid(host):
		return null
	var existing: Node = host.get_node_or_null("TutorialOverlay")
	if existing != null:
		if not existing.is_queued_for_deletion() and existing is Control:
			(existing as Control).move_to_front()
			return existing as Control
		host.remove_child(existing)
		existing.queue_free()

	var state: Dictionary = {"index": 0, "closed": false}
	var dots: Array = []
	var layer: TutorialLayer = TutorialLayer.new()
	layer.name = "TutorialOverlay"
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

	# Header: kicker + page counter + close.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	column.add_child(header)
	var kicker_label := Kit.make_label("", 16, Kit.GOLD)
	kicker_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	kicker_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(kicker_label)
	var page_counter := Kit.make_label("1 / %d" % PAGES.size(), 16, Kit.MUTED)
	page_counter.name = "TutorialPageCounter"
	page_counter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(page_counter)
	var close_button := Kit.make_button("关闭", "ghost")
	close_button.name = "TutorialCloseButton"
	close_button.custom_minimum_size = Vector2(76, 32)
	close_button.tooltip_text = "关闭新手教学（Esc）"
	header.add_child(close_button)

	var title_label := Kit.make_title("", 34)
	title_label.name = "TutorialPageTitle"
	column.add_child(title_label)

	var lead_label := Kit.make_label("", 17, Kit.PARCHMENT, true)
	lead_label.name = "TutorialPageLead"
	column.add_child(lead_label)

	var scroll := ScrollContainer.new()
	scroll.name = "TutorialScroll"
	scroll.custom_minimum_size = Vector2(0, 400)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var page_root := VBoxContainer.new()
	page_root.name = "TutorialPageBody"
	page_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_root.add_theme_constant_override("separation", 12)
	scroll.add_child(page_root)

	# Footer: skip, page dots, previous / next.
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	column.add_child(footer)
	var skip_button := Kit.make_button("跳过", "ghost")
	skip_button.name = "TutorialSkipButton"
	skip_button.custom_minimum_size = Vector2(96, 42)
	skip_button.focus_mode = Control.FOCUS_ALL
	skip_button.tooltip_text = "关闭教学（Esc）"
	footer.add_child(skip_button)
	var dots_row := HBoxContainer.new()
	dots_row.alignment = BoxContainer.ALIGNMENT_CENTER
	dots_row.add_theme_constant_override("separation", 6)
	dots_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(dots_row)
	for dot_index in range(PAGES.size()):
		var dot := Panel.new()
		dot.custom_minimum_size = Vector2(16, 5)
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dot.add_theme_stylebox_override("panel", Kit.flat_style(Color(Kit.GOLD, 0.25), Color.TRANSPARENT, 0, 3, 0, 0))
		dots_row.add_child(dot)
		dots.append(dot)
	var prev_button := Kit.make_button("上一步", "normal")
	prev_button.name = "TutorialPrevButton"
	prev_button.custom_minimum_size = Vector2(120, 42)
	prev_button.focus_mode = Control.FOCUS_ALL
	footer.add_child(prev_button)
	var next_button := Kit.make_button("下一步", "primary")
	next_button.name = "TutorialNextButton"
	next_button.custom_minimum_size = Vector2(148, 42)
	next_button.focus_mode = Control.FOCUS_ALL
	footer.add_child(next_button)

	var show_page := func(index: int) -> void:
		var page_index: int = clampi(index, 0, PAGES.size() - 1)
		state["index"] = page_index
		layer.set_meta("page_index", page_index)
		var page_value: Variant = PAGES[page_index]
		var page: Dictionary = page_value as Dictionary
		kicker_label.text = str(page.get("kicker", ""))
		title_label.text = str(page.get("title", ""))
		lead_label.text = str(page.get("lead", ""))
		page_counter.text = PAGE_COUNT_TEXT % [page_index + 1, PAGES.size()]
		Kit.clear_children(page_root)
		page_root.add_child(_build_page(page))
		scroll.scroll_vertical = 0
		prev_button.disabled = page_index <= 0
		if page_index >= PAGES.size() - 1:
			next_button.text = "开始游戏"
		else:
			next_button.text = "下一步"
		for dot_index in range(dots.size()):
			var dot: Panel = dots[dot_index] as Panel
			var dot_color: Color = Kit.GOLD_BRIGHT if dot_index == page_index else Color(Kit.GOLD, 0.25)
			dot.add_theme_stylebox_override("panel", Kit.flat_style(dot_color, Color.TRANSPARENT, 0, 3, 0, 0))

	var close_overlay := func() -> void:
		if bool(state.get("closed", false)):
			return
		state["closed"] = true
		mark_seen()
		if is_instance_valid(layer):
			layer.queue_free()
		if on_close.is_valid():
			on_close.call()
	layer.on_escape = close_overlay

	prev_button.pressed.connect(func() -> void:
		show_page.call(int(state["index"]) - 1)
	)
	next_button.pressed.connect(func() -> void:
		var current: int = int(state["index"])
		if current >= PAGES.size() - 1:
			close_overlay.call()
		else:
			show_page.call(current + 1)
	)
	skip_button.pressed.connect(close_overlay)
	close_button.pressed.connect(close_overlay)

	show_page.call(0)
	next_button.call_deferred("grab_focus")
	return layer


# ---------------------------------------------------------------------------
# Page builders
# ---------------------------------------------------------------------------

static func _build_page(page: Dictionary) -> Control:
	var kind: String = str(page.get("kind", ""))
	match kind:
		"goal":
			return _build_goal_page(page)
		"flow":
			return _build_flow_page(page)
		"declare":
			return _build_declare_page(page)
		"inspect":
			return _build_inspect_page(page)
		"offer":
			return _build_offer_page(page)
		"debt":
			return _build_debt_page(page)
		"scoring":
			return _build_scoring_page(page)
		"royal":
			return _build_royal_page(page)
		"controls":
			return _build_controls_page(page)
		_:
			var fallback := VBoxContainer.new()
			fallback.add_child(Kit.make_label(str(page.get("lead", "")), 17, Kit.TEXT, true))
			return fallback


static func _accent_color(key: String) -> Color:
	match key:
		"green":
			return Kit.GREEN
		"red":
			return Kit.RED
		"blue":
			return Kit.BLUE
		_:
			return Kit.GOLD_BRIGHT


static func _bullet_list(items: Array, accent: Color = Kit.GOLD) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 7)
	for item in items:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		column.add_child(row)
		var marker := Kit.make_label("◆", 13, accent)
		marker.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(marker)
		row.add_child(Kit.make_label(str(item), 16, Kit.TEXT, true))
	return column


static func _callout(text: String, accent: Color = Kit.GOLD) -> PanelContainer:
	var panel := Kit.make_panel(Kit.flat_style(Color(accent, 0.09), Color(accent, 0.5), 1, 8, 14, 9))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	panel.add_child(row)
	var bar := ColorRect.new()
	bar.color = accent
	bar.custom_minimum_size = Vector2(4, 0)
	bar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar)
	var label := Kit.make_label(text, 16, Kit.PARCHMENT, true)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	return panel


static func _flow_row(items: Array, accent: Color = Kit.GOLD, font_size: int = 17) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	for index in range(items.size()):
		if index > 0:
			var arrow := Kit.make_label("→", font_size + 2, Kit.GOLD_DIM)
			arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(arrow)
		var chip_panel := Kit.make_panel(Kit.flat_style(Color(0.19, 0.14, 0.085, 0.95), Color(accent, 0.5), 1, 8, 12, 6))
		chip_panel.add_child(Kit.make_label(str(items[index]), font_size, Kit.PARCHMENT))
		row.add_child(chip_panel)
	return row


static func _info_card(glyph: String, heading: String, body: String, accent: Color = Kit.GOLD_BRIGHT, glyph_size: int = 26) -> PanelContainer:
	var panel := Kit.make_panel(Kit.flat_style(Color(0.135, 0.098, 0.062, 0.94), Color(accent, 0.55), 1, 10, 14, 12))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	column.add_child(head)
	head.add_child(Kit.make_label(glyph, glyph_size, accent))
	var heading_label := Kit.make_label(heading, 20, Kit.GOLD_BRIGHT)
	heading_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(heading_label)
	column.add_child(Kit.make_label(body, 15, Kit.TEXT, true))
	return panel


static func _data_table(headers: Array, rows: Array, widths: Array, accent: Color = Kit.GOLD, right_cols: Array = []) -> PanelContainer:
	var panel := Kit.make_panel(Kit.flat_style(Color(0.075, 0.055, 0.037, 0.88), Color("#4d3b28"), 1, 10, 14, 9))
	var grid := GridContainer.new()
	grid.columns = maxi(1, headers.size())
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 5)
	panel.add_child(grid)
	for col in range(headers.size()):
		var heading := Kit.make_label(str(headers[col]), 14, accent)
		heading.custom_minimum_size = Vector2(float(widths[col]) if col < widths.size() else 0.0, 0)
		if right_cols.has(col):
			heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(heading)
	for row_value in rows:
		var row: Array = row_value as Array
		for col in range(headers.size()):
			var cell_text: String = str(row[col]) if col < row.size() else ""
			var cell := Kit.make_label(cell_text, 15, Kit.TEXT)
			cell.custom_minimum_size = Vector2(float(widths[col]) if col < widths.size() else 0.0, 0)
			if right_cols.has(col):
				cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			grid.add_child(cell)
	return panel


static func _build_goal_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	var pillars_row := HBoxContainer.new()
	pillars_row.add_theme_constant_override("separation", 12)
	column.add_child(pillars_row)
	var pillars: Array = page.get("pillars", []) as Array
	for pillar_value in pillars:
		var pillar: Dictionary = pillar_value as Dictionary
		var accent: Color = _accent_color(str(pillar.get("accent", "gold")))
		var panel := Kit.make_panel(Kit.flat_style(Color(0.135, 0.098, 0.062, 0.94), Color(accent, 0.5), 1, 12, 16, 14))
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pillars_row.add_child(panel)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 6)
		panel.add_child(col)
		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", 10)
		col.add_child(top)
		var glyph_panel := Kit.make_panel(Kit.flat_style(Color(accent, 0.14), Color(accent, 0.55), 1, 18, 12, 5))
		var glyph_label := Kit.make_label(str(pillar.get("glyph", "◆")), 26, accent)
		glyph_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		glyph_panel.add_child(glyph_label)
		top.add_child(glyph_panel)
		var name_col := VBoxContainer.new()
		name_col.add_theme_constant_override("separation", 0)
		name_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_col)
		name_col.add_child(Kit.make_label(str(pillar.get("name", "")), 22, Kit.GOLD_BRIGHT))
		name_col.add_child(Kit.make_label(str(pillar.get("line", "")), 14, Kit.GOLD))
		col.add_child(Kit.make_label(str(pillar.get("desc", "")), 15, Kit.TEXT, true))
	column.add_child(_flow_row(page.get("formula", []) as Array, Kit.GOLD_BRIGHT, 18))
	column.add_child(_callout(str(page.get("note", "")), Kit.GOLD))
	return column


static func _build_flow_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	column.add_child(row)
	var steps: Array = page.get("steps", []) as Array
	for index in range(steps.size()):
		if index > 0:
			var arrow := Kit.make_label("→", 22, Kit.GOLD_DIM)
			arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			arrow.custom_minimum_size = Vector2(20, 0)
			arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			row.add_child(arrow)
		var step: Dictionary = steps[index] as Dictionary
		var panel := Kit.make_panel(Kit.flat_style(Color(0.135, 0.098, 0.062, 0.94), Color(Kit.GOLD, 0.42), 1, 10, 12, 10))
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.custom_minimum_size = Vector2(0, 216)
		row.add_child(panel)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 6)
		panel.add_child(col)
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 8)
		col.add_child(head)
		var badge := Kit.make_panel(Kit.flat_style(Kit.GOLD, Color(Kit.GOLD_BRIGHT, 0.9), 1, 14, 9, 1))
		var badge_label := Kit.make_label(str(step.get("num", "")), 17, Kit.INK)
		badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.add_child(badge_label)
		head.add_child(badge)
		var name_label := Kit.make_label(str(step.get("name", "")), 20, Kit.GOLD_BRIGHT)
		name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(name_label)
		col.add_child(Kit.make_label(str(step.get("tag", "")), 14, Kit.GOLD))
		col.add_child(Kit.make_label(str(step.get("desc", "")), 14, Kit.TEXT, true))
	column.add_child(_callout(str(page.get("note", "")), Kit.BLUE))
	return column


static func _build_declare_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)

	var bag_panel := Kit.make_panel(Kit.flat_style(Color(0.135, 0.098, 0.062, 0.94), Color(Kit.GOLD, 0.45), 1, 10, 16, 12))
	bag_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bag_panel.custom_minimum_size = Vector2(0, 168)
	row.add_child(bag_panel)
	var bag_col := VBoxContainer.new()
	bag_col.add_theme_constant_override("separation", 8)
	bag_panel.add_child(bag_col)
	bag_col.add_child(Kit.make_label(str(page.get("bag_caption", "")), 16, Kit.GOLD))
	var bag_row := HBoxContainer.new()
	bag_row.add_theme_constant_override("separation", 14)
	bag_row.alignment = BoxContainer.ALIGNMENT_CENTER
	bag_col.add_child(bag_row)
	var bag: Array = page.get("bag", []) as Array
	for item_value in bag:
		var item: Dictionary = item_value as Dictionary
		var card_type: int = int(item.get("type", 0))
		var card_column := VBoxContainer.new()
		card_column.add_theme_constant_override("separation", 4)
		bag_row.add_child(card_column)
		card_column.add_child(Kit.make_card_image(card_type, Vector2(56, 78)))
		var count_label := Kit.make_label("%s ×%d" % [_card_name(card_type), int(item.get("count", 0))], 15, Kit.PARCHMENT)
		count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		card_column.add_child(count_label)

	var arrow_box := VBoxContainer.new()
	arrow_box.alignment = BoxContainer.ALIGNMENT_CENTER
	arrow_box.custom_minimum_size = Vector2(104, 0)
	row.add_child(arrow_box)
	var arrow_label := Kit.make_label("→", 34, Kit.GOLD_BRIGHT)
	arrow_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	arrow_box.add_child(arrow_label)
	var match_label := Kit.make_label("数量对得上", 14, Kit.GREEN)
	match_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	arrow_box.add_child(match_label)

	var declared_value: Variant = page.get("declared", {})
	var declared: Dictionary = declared_value as Dictionary if declared_value is Dictionary else {}
	var declared_type: int = int(declared.get("type", 0))
	var declared_count: int = int(declared.get("count", 0))
	var declared_panel := Kit.make_panel(Kit.flat_style(Color(0.135, 0.098, 0.062, 0.94), Color(Kit.GREEN, 0.5), 1, 10, 16, 12))
	declared_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	declared_panel.custom_minimum_size = Vector2(0, 168)
	row.add_child(declared_panel)
	var declared_col := VBoxContainer.new()
	declared_col.add_theme_constant_override("separation", 8)
	declared_panel.add_child(declared_col)
	declared_col.add_child(Kit.make_label(str(page.get("declared_caption", "")), 16, Kit.GOLD))
	var declared_row := HBoxContainer.new()
	declared_row.add_theme_constant_override("separation", 14)
	declared_row.alignment = BoxContainer.ALIGNMENT_CENTER
	declared_col.add_child(declared_row)
	declared_row.add_child(Kit.make_card_image(declared_type, Vector2(56, 78)))
	var declared_text_col := VBoxContainer.new()
	declared_text_col.add_theme_constant_override("separation", 2)
	declared_text_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	declared_row.add_child(declared_text_col)
	declared_text_col.add_child(Kit.make_label("%s ×%d" % [_card_name(declared_type), declared_count], 22, Kit.PARCHMENT))
	declared_text_col.add_child(Kit.make_label("数量 %d = 袋中 %d 张 ✓" % [declared_count, _bag_total(bag)], 14, Kit.GREEN))

	column.add_child(_bullet_list(page.get("bullets", []) as Array))
	column.add_child(_callout(str(page.get("note", "")), Kit.GOLD))
	return column


static func _build_inspect_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	column.add_child(row)
	var outcomes: Array = page.get("outcomes", []) as Array
	for outcome_value in outcomes:
		var outcome: Dictionary = outcome_value as Dictionary
		var accent: Color = _accent_color(str(outcome.get("accent", "gold")))
		var border_width: int = 2 if accent != Kit.GOLD_BRIGHT else 1
		var panel := Kit.make_panel(Kit.flat_style(Color(0.135, 0.098, 0.062, 0.94), Color(accent, 0.6), border_width, 10, 14, 12))
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(panel)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 6)
		panel.add_child(col)
		var tag_panel := Kit.make_panel(Kit.flat_style(Color(accent, 0.16), Color(accent, 0.65), 1, 6, 10, 4))
		tag_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		tag_panel.add_child(Kit.make_label(str(outcome.get("tag", "")), 14, accent))
		col.add_child(tag_panel)
		col.add_child(Kit.make_label(str(outcome.get("heading", "")), 19, Kit.GOLD_BRIGHT, true))
		col.add_child(_bullet_list(outcome.get("bullets", []) as Array, accent))
	column.add_child(_callout(str(page.get("note", "")), Kit.GOLD))
	return column


static func _build_offer_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	column.add_child(row)
	var kinds: Array = page.get("kinds", []) as Array
	for kind_value in kinds:
		var kind: Dictionary = kind_value as Dictionary
		row.add_child(_info_card(str(kind.get("glyph", "◆")), str(kind.get("name", "")), str(kind.get("desc", "")), Kit.GOLD_BRIGHT, 26))
	column.add_child(_flow_row(page.get("flow", []) as Array, Kit.GOLD_BRIGHT, 16))
	column.add_child(_bullet_list(page.get("bullets", []) as Array))
	var warn_text: String = str(page.get("warn", ""))
	if not warn_text.is_empty():
		column.add_child(_callout(warn_text, Kit.RED))
	column.add_child(_callout(str(page.get("note", "")), Kit.GOLD))
	return column


static func _build_debt_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	column.add_child(_flow_row(page.get("example", []) as Array, Kit.GOLD_BRIGHT, 16))
	var steps: Array = page.get("steps", []) as Array
	for step_value in steps:
		var step: Dictionary = step_value as Dictionary
		var panel := Kit.make_panel(Kit.flat_style(Color(0.12, 0.09, 0.058, 0.9), Color(Kit.GOLD, 0.32), 1, 9, 14, 8))
		column.add_child(panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		panel.add_child(row)
		var badge := Kit.make_panel(Kit.flat_style(Color(Kit.GOLD, 0.2), Kit.GOLD_DIM, 1, 15, 10, 2))
		badge.custom_minimum_size = Vector2(34, 0)
		badge.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var num_label := Kit.make_label(str(step.get("num", "")), 18, Kit.GOLD_BRIGHT)
		num_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.add_child(num_label)
		row.add_child(badge)
		var text_col := VBoxContainer.new()
		text_col.add_theme_constant_override("separation", 2)
		text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text_col)
		text_col.add_child(Kit.make_label(str(step.get("name", "")), 19, Kit.GOLD_BRIGHT))
		text_col.add_child(Kit.make_label(str(step.get("desc", "")), 15, Kit.TEXT, true))
	column.add_child(_callout(str(page.get("note", "")), Kit.BLUE))
	return column


static func _build_scoring_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	column.add_child(_flow_row(page.get("formula", []) as Array, Kit.GOLD_BRIGHT, 18))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)

	var bonus_panel := Kit.make_panel(Kit.flat_style(Color(0.09, 0.066, 0.044, 0.88), Color("#4d3b28"), 1, 10, 14, 10))
	bonus_panel.custom_minimum_size = Vector2(420, 0)
	row.add_child(bonus_panel)
	var bonus_col := VBoxContainer.new()
	bonus_col.add_theme_constant_override("separation", 7)
	bonus_panel.add_child(bonus_col)
	bonus_col.add_child(Kit.make_label("国王 / 王后奖励", 18, Kit.GOLD_BRIGHT))
	bonus_col.add_child(_data_table(page.get("bonus_headers", []) as Array, page.get("bonus_rows", []) as Array, [150, 100, 100], Kit.GOLD, [1, 2]))

	var tie_panel := Kit.make_panel(Kit.flat_style(Color(0.09, 0.066, 0.044, 0.88), Color("#4d3b28"), 1, 10, 14, 10))
	tie_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(tie_panel)
	var tie_col := VBoxContainer.new()
	tie_col.add_theme_constant_override("separation", 7)
	tie_panel.add_child(tie_col)
	tie_col.add_child(Kit.make_label("平手与并列", 18, Kit.GOLD_BRIGHT))
	tie_col.add_child(_bullet_list(page.get("tiebreak", []) as Array, Kit.BLUE))
	tie_col.add_child(_bullet_list(page.get("bullets", []) as Array, Kit.GOLD))
	column.add_child(_callout(str(page.get("note", "")), Kit.GOLD))
	return column


static func _build_royal_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	column.add_child(_data_table(page.get("headers", []) as Array, page.get("rows", []) as Array, [230, 110, 110, 250], Kit.GOLD_BRIGHT, [1, 2]))
	column.add_child(_bullet_list(page.get("bullets", []) as Array, Kit.GOLD))
	column.add_child(_callout(str(page.get("note", "")), Kit.GOLD))
	return column


static func _build_controls_page(page: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 8)
	column.add_child(grid)
	var controls: Array = page.get("controls", []) as Array
	for control_value in controls:
		var control: Dictionary = control_value as Dictionary
		var panel := Kit.make_panel(Kit.flat_style(Color(0.12, 0.09, 0.058, 0.9), Color(Kit.GOLD, 0.32), 1, 9, 12, 8))
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		panel.add_child(row)
		var key_panel := Kit.make_panel(Kit.flat_style(Color(Kit.GOLD, 0.16), Color(Kit.GOLD, 0.6), 1, 6, 10, 3))
		key_panel.custom_minimum_size = Vector2(112, 0)
		var key_label := Kit.make_label(str(control.get("key", "")), 15, Kit.GOLD_BRIGHT)
		key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		key_panel.add_child(key_label)
		row.add_child(key_panel)
		var text_label := Kit.make_label(str(control.get("text", "")), 15, Kit.TEXT, true)
		text_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text_label)
	column.add_child(_callout(str(page.get("note", "")), Kit.GOLD_BRIGHT))
	return column


static func _card_name(card_type: int) -> String:
	if card_type >= 0 and card_type < Kit.CARD_NAMES_CN.size():
		return str(Kit.CARD_NAMES_CN[card_type])
	return "?"


static func _bag_total(bag: Array) -> int:
	var total: int = 0
	for item_value in bag:
		if item_value is Dictionary:
			total += int((item_value as Dictionary).get("count", 0))
	return total
