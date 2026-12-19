extends RefCounted
## Shared in-game rules quick reference and first-time help overlay.

const Kit = preload("res://scripts/ui_kit.gd")

const GOLD := "#f4d27f"
const TEXT := "#f2e6ce"
const MUTED := "#b7a383"
const GREEN := "#6aa35f"
const RED := "#ce6154"


static func _head(text: String) -> String:
	return "\n[color=%s][font_size=22]%s[/font_size][/color]\n" % [GOLD, text]


static func _sub(text: String) -> String:
	return "\n[color=%s][b]%s[/b][/color]\n" % [GOLD, text]


static func build_bbcode(options: Dictionary = {}) -> String:
	var royal := bool(options.get("use_royal_goods", false))
	var hand_size := int(options.get("hand_size", 6))
	var remove_random := int(options.get("remove_random", 0))
	var timeout_seconds := int(options.get("turn_timeout", 0))
	var quick_game := bool(options.get("quick_game", false))
	var parts: Array = []
	parts.append("[color=%s]你是商人，也可能轮流当关长。把货物带进诺丁汉市场，最后资产最多的人获胜。[/color]\n" % TEXT)

	parts.append(_head("每回合五个阶段"))
	parts.append("[color=%s][b]1. 市场[/b][/color]　从关长左边开始，每人可弃掉最多 5 张手牌，再从弃牌堆（必须先拿）和牌堆补回至 %d 张。\n" % [TEXT, hand_size])
	parts.append("[color=%s][b]2. 装袋[/b][/color]　所有商人同时把 1–5 张手牌放进自己的袋子，封袋后不能更改。\n" % TEXT)
	parts.append("[color=%s][b]3. 申报[/b][/color]　从关长左边开始，每人申报一种合法货物，数量必须等于袋中卡片数（1–5）；种类可以撒谎。\n" % TEXT)
	parts.append("[color=%s][b]4. 检查[/b][/color]　关长逐一处理袋子：接受贿赂、直接放行，或开袋检查。\n" % TEXT)
	if quick_game:
		parts.append("[color=%s][b]5. 回合结束[/b][/color]　关长完成结算，所有人补牌；轮到下一位关长。[b]本局为快速局：每人只当 1 次关长。[/b]\n" % TEXT)
	else:
		parts.append("[color=%s][b]5. 回合结束[/b][/color]　关长完成结算，所有人补牌；轮到下一位关长。3 人局每人当 3 次关长，4–5 人局每人当 2 次。\n" % TEXT)

	parts.append(_head("检查结果"))
	parts.append("[color=%s]袋子放行：[/color]合法货物公开放进摊位；违禁品只公开数量、保持种类保密。\n" % GREEN)
	parts.append("[color=%s]被检查且完全说真话：[/color]关长按袋中每张合法货物的罚金赔给你，货物全部进入摊位。\n" % GREEN)
	parts.append("[color=%s]被检查且说谎：[/color]与申报相符的货物保留；其余全部没收（合法与违禁都一样），你按被没收卡牌的罚金向关长交罚款。\n" % RED)

	parts.append(_head("贿赂与正式报价"))
	parts.append("• 可以贿赂金币、货架上的货物、承诺袋中货物；[b]不能使用手牌[/b]。\n")
	parts.append("• 正式报价会在牌桌上公开显示。关长可以接受报价并放行，也可以拒绝并检查。\n")
	parts.append("• 袋中承诺只有袋里确实存在该货物时才需要支付；未来的口头承诺不具约束力。\n")
	parts.append("• 放行未检查时，违禁品和皇家货物都要保持面朝下，只公开数量。\n")

	parts.append(_head("金币不足时"))
	parts.append("1. 先用摊位上的合法货物抵债，价值达到欠款即可，不找零。\n")
	parts.append("2. 合法货物不够时，必须再交出违禁品补足差额。\n")
	parts.append("3. 全部货物交出仍不足，剩余债务免除。\n")
	parts.append("4. 收到货物的一方把它们放进自己的摊位。\n")

	parts.append(_head("终局计分"))
	parts.append("总分 = 金币 + 摊位上全部货物（合法/违禁/皇家）的面值 + 国王/王后奖励。\n")
	parts.append("国王/王后：苹果 20/10，奶酪 15/10，面包 15/10，鸡肉 10/5。\n")
	parts.append("国王并列：国王+王后奖励相加，由并列者平分（向下取整），不再发王后奖。\n")
	parts.append("王后并列：王后奖励由并列者平分（向下取整）。\n")
	parts.append("总分相同：先比合法货物张数，再比违禁品张数（皇家货物算违禁品）。\n")
	if royal:
		parts.append("[color=%s]皇家货物在终局按卡面“计为”数量折算成对应合法货物，参与国王/王后争夺；但结算平手时不计为合法货物张数。[/color]\n" % GOLD)

	parts.append(_head("本局启用规则"))
	var active: Array = []
	if royal:
		active.append("皇家货物 Royal Goods")
	if hand_size == 7:
		active.append("七张手牌")
	if remove_random > 0:
		active.append("开局随机移除 %d 张牌" % remove_random)
	if timeout_seconds > 0:
		active.append("行动限时 %d 秒" % timeout_seconds)
	if quick_game:
		active.append("快速局（每人只当 1 次关长）")
	if active.is_empty():
		parts.append("基础版规则（未启用可选规则）。\n")
	else:
		for item in active:
			parts.append("• %s\n" % item)

	if royal:
		parts.append(_sub("皇家货物（属于违禁品）"))
		parts.append("青苹果 4 金/罚 3，计为 2 苹果；金苹果 6/4，计为 3 苹果。\n")
		parts.append("古达奶酪 6/4，计为 2 奶酪；蓝纹奶酪 9/5，计为 3 奶酪。\n")
		parts.append("黑麦面包 6/4，计为 2 面包；裸麦面包 9/5，计为 3 面包。\n")
		parts.append("皇家公鸡 8/4，计为 2 鸡肉。\n")
		parts.append("它们和普通违禁品一样走私、被没收和交罚款；3 人局会移除其中 6 张。\n")

	parts.append(_head("操作提示"))
	parts.append("• 按住 [b]V[/b] 或屏幕“按住说话”按钮与朋友语音；建议戴耳机。\n")
	parts.append("• [b]F11[/b] 切换全屏；主菜单可选 60 FPS、跟随显示器或无限帧率。\n")
	parts.append("• 画面右下/左下按钮提供“静音自己”和“关闭收听”。\n")
	parts.append("• 如果阶段卡住，先确认是否正在等待另一位玩家行动（房主可以暂停或继续游戏）。\n")
	parts.append("\n[color=%s]本速查为方便游玩而写，详细数值与规则差异见 docs/game-rules.md。[/color]" % MUTED)
	return "".join(parts)


static func show_overlay(host: Control, options: Dictionary = {}, on_close: Callable = Callable()) -> Control:
	var layer := Control.new()
	layer.name = "RulesOverlay"
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.z_index = 100
	host.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var dim := ColorRect.new()
	dim.color = Color(0.025, 0.017, 0.011, 0.82)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)

	var panel := Kit.make_panel(Kit.flat_style(Color(0.09, 0.065, 0.043, 0.985), Color("#9d7e48"), 2, 14, 28, 22))
	panel.custom_minimum_size = Vector2(1120, 0)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)
	column.add_child(Kit.make_title("玩法速查", 34))
	var sub := Kit.make_label("第一次玩？先看“每回合五个阶段”和“检查结果”，剩下的对局中随时点右上角“规则”再看。", 15, Kit.MUTED, true)
	column.add_child(sub)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 560)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var text := RichTextLabel.new()
	text.bbcode_enabled = true
	text.fit_content = true
	text.scroll_active = false
	text.selection_enabled = false
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_font_size_override("normal_font_size", 17)
	text.add_theme_font_size_override("bold_font_size", 17)
	text.add_theme_color_override("default_color", Kit.TEXT)
	text.text = build_bbcode(options)
	scroll.add_child(text)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 12)
	column.add_child(bottom)
	var hint := Kit.make_label("可以滚动；关闭后仍可随时点“规则”打开。", 14, Kit.MUTED)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(hint)
	var close_button := Kit.make_button("知道了", "primary")
	close_button.custom_minimum_size = Vector2(180, 44)
	close_button.focus_mode = Control.FOCUS_ALL
	bottom.add_child(close_button)
	var close_layer := func() -> void:
		if is_instance_valid(layer):
			layer.queue_free()
		if on_close.is_valid():
			on_close.call()
	close_button.pressed.connect(close_layer)
	close_button.call_deferred("grab_focus")
	return layer
