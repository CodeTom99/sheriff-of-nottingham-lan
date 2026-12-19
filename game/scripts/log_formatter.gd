extends RefCounted
## Turns C++ game events into concise BBCode lines for the table log.

const Kit = preload("res://scripts/ui_kit.gd")


static func _c(text: String, color: Color) -> String:
	return "[color=%s]%s[/color]" % [Kit.color_hex(color), text]


static func _escape(text: String) -> String:
	return text.replace("[", "[lb]")


static func _name(names: Array, index: int) -> String:
	if index >= 0 and index < names.size():
		return _c(_escape(str(names[index])), Kit.GOLD_BRIGHT)
	return _c("?", Kit.MUTED)


static func _goods(counts: Variant, empty_text: String = "无") -> String:
	if not (counts is Array):
		return empty_text
	var parts: Array = []
	for index in range(mini(counts.size(), Kit.CARD_NAMES_CN.size())):
		var amount := int(counts[index])
		if amount > 0:
			var color := Kit.GREEN if Kit.CARD_LEGAL[index] else Kit.RED
			parts.append(_c("%s×%d" % [Kit.CARD_NAMES_CN[index], amount], color))
	if parts.is_empty():
		return _c(empty_text, Kit.MUTED)
	return "、".join(parts)


static func _goods_from_types(types: Variant) -> String:
	if not (types is Array) or types.is_empty():
		return _c("无", Kit.MUTED)
	var counts := Kit.empty_counts()
	for entry in types:
		var card_type := int(entry)
		if card_type >= 0 and card_type < counts.size():
			counts[card_type] += 1
	return _goods(counts)


static func _sum(counts: Variant) -> int:
	if not (counts is Array):
		return 0
	var total := 0
	for entry in counts:
		total += int(entry)
	return total


static func _contents_summary(contents: Variant) -> String:
	return _goods(contents)


static func format_event(event: Dictionary, names: Array) -> String:
	var kind := str(event.get("event", ""))
	match kind:
		"game_start":
			var total_rounds := int(event.get("total_rounds", 0))
			var start_text := _c("游戏开始。", Kit.GOLD) + " 共 %d 轮，起始关长 %s。" % [total_rounds, _name(names, int(event.get("sheriff", -1)))]
			var start_options: Variant = event.get("options", {})
			if start_options is Dictionary:
				var tags: Array = []
				if bool(start_options.get("use_royal_goods", false)):
					tags.append("皇家货物")
				if int(start_options.get("hand_size", 6)) == 7:
					tags.append("七张手牌")
				if int(start_options.get("remove_random", 0)) > 0:
					tags.append("随机移除 %d 张" % int(start_options.get("remove_random", 0)))
				if bool(start_options.get("quick_game", false)):
					tags.append("快速局")
				if not tags.is_empty():
					start_text += " 可选规则：" + "、".join(tags) + "。"
			return start_text
		"random_remove":
			return _c("开局随机移除了 %d 张牌（不公开）。" % int(event.get("count", 0)), Kit.MUTED)
		"round_start":
			return _c("第 %d 轮" % int(event.get("round", 0)), Kit.GOLD) + " · 关长 %s。" % _name(names, int(event.get("sheriff", -1)))
		"market_draw":
			var set_aside: Variant = event.get("set_aside", [])
			var actor := int(event.get("player", -1))
			if _sum(set_aside) == 0:
				return "%s 跳过换牌。" % _name(names, actor)
			var parts: Array = []
			parts.append("弃掉 " + _goods(set_aside))
			var took: Variant = event.get("took_discard", [])
			if took is Array and not took.is_empty():
				parts.append("从弃牌堆拿 " + _goods_from_types(took))
			var from_deck := int(event.get("from_deck", 0))
			if from_deck > 0:
				parts.append("从牌堆补 %d 张" % from_deck)
			return "%s 换牌：%s。" % [_name(names, actor), "，".join(parts)]
		"bag_loaded":
			return "%s 封好了袋子。" % _name(names, int(event.get("player", -1)))
		"declared":
			var player := int(event.get("player", -1))
			var goods := int(event.get("goods", 0))
			var count := int(event.get("count", 0))
			var good_name: String = Kit.CARD_NAMES_CN[goods] if goods >= 0 and goods < Kit.CARD_NAMES_CN.size() else "?"
			return "%s 看着关长说：我的袋子里有 %s ×%d。" % [_name(names, player), _c(good_name, Kit.GREEN), count]
		"target_selected":
			return "关长 %s 准备处理 %s 的袋子。" % [_name(names, int(event.get("sheriff", -1))), _name(names, int(event.get("target", -1)))]
		"bag_passed":
			var player := int(event.get("player", -1))
			var text := "%s 的袋子被放行。" % _name(names, player)
			if bool(event.get("bribed", false)):
				var bribe: Variant = event.get("bribe", {})
				if bribe is Dictionary:
					var bribe_parts: Array = []
					var gold := int(bribe.get("gold", 0))
					if gold > 0:
						bribe_parts.append("%d 金币" % gold)
					var stand_goods: Variant = bribe.get("stand_goods", [])
					if _sum(stand_goods) > 0:
						bribe_parts.append("货架货物 " + _goods(stand_goods))
					var paid: Variant = bribe.get("bag_goods_paid", [])
					var promised: Variant = bribe.get("bag_goods_promised", [])
					if _sum(paid) > 0:
						var paid_text := "袋中实付 " + _goods(paid)
						if _sum(promised) > _sum(paid):
							paid_text += "（承诺 " + _goods(promised) + "）"
						bribe_parts.append(paid_text)
					if bribe_parts.is_empty():
						text += " 关长收下了一笔空头贿赂。"
					else:
						text += " 关长收下贿赂：" + "，".join(bribe_parts) + "。"
			var revealed_legal: Variant = event.get("revealed_legal", [])
			var contraband := int(event.get("revealed_contraband_count", 0))
			text += " 公开合法货物：" + _goods(revealed_legal) + "；违禁品 ×%d。" % contraband
			return text
		"bag_inspected":
			var player := int(event.get("player", -1))
			if bool(event.get("truthful", false)):
				return "%s 的袋子被打开，申报属实！关长赔偿 %d 金币。货物：%s。" % [
					_name(names, player), int(event.get("compensation", 0)), _goods(event.get("contents", []))]
			return "%s 的袋子被打开，申报不实！查获：%s，罚款 %d 金币；放行：%s。" % [
				_name(names, player), _goods(event.get("confiscated", [])), int(event.get("fine", 0)), _goods(event.get("kept", []))]
		"payment":
			var payer := int(event.get("from", -1))
			var payee := int(event.get("to", -1))
			var amount := int(event.get("amount", 0))
			var remaining := int(event.get("remaining", 0))
			if remaining > 0:
				if bool(event.get("pending", false)):
					return "%s 向 %s 支付 %d 金币（%s），金币不足，尚欠 %d，需用货物抵债。" % [
						_name(names, payer), _name(names, payee), amount, _reason(str(event.get("reason", ""))), remaining]
				return "%s 无法支付 %d 金币，且没有货物可抵，剩余债务免除。" % [_name(names, payer), amount]
			return "%s 向 %s 支付 %d 金币（%s）。" % [_name(names, payer), _name(names, payee), amount, _reason(str(event.get("reason", "")))]
		"debt_paid":
			return "%s 用 %s 抵偿给 %s。" % [
				_name(names, int(event.get("from", -1))), _goods(event.get("goods", [])), _name(names, int(event.get("to", -1)))]
		"reshuffle":
			return _c("牌堆用尽，弃牌堆重新洗牌。", Kit.MUTED)
		"game_over":
			var winners: Variant = event.get("winners", [])
			var winner_names: Array = []
			if winners is Array:
				for winner in winners:
					winner_names.append(str(names[int(winner)]) if int(winner) >= 0 and int(winner) < names.size() else "?")
			return _c("游戏结束！", Kit.GOLD_BRIGHT) + " 胜者：" + "、".join(winner_names) + "。"
		_:
			return ""


static func _reason(reason: String) -> String:
	match reason:
		"inspection_fine":
			return "检查罚款"
		"sheriff_compensation":
			return "错误检查的赔偿"
		_:
			return reason


static func build_log(events: Array, names: Array, limit: int = 120) -> String:
	var lines: Array = []
	var start := maxi(0, events.size() - limit)
	for index in range(start, events.size()):
		var event: Variant = events[index]
		if event is Dictionary:
			var line := format_event(event, names)
			if not line.is_empty():
				lines.append(line)
	return "\n".join(lines)
