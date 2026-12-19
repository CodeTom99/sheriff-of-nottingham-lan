extends RefCounted
## Tiny test bot used by the headless LAN integration tests.


static func counts_array() -> Array:
	var result: Array = []
	result.resize(15)
	result.fill(0)
	return result


static func next_action(view: Dictionary, my_index: int) -> Dictionary:
	var pending = view.get("pending")
	if pending != null:
		if int(pending.get("debtor", -1)) != my_index:
			return {}
		return _pay_debt_action(view, my_index, pending)

	var phase := str(view.get("phase", ""))
	var sheriff := int(view.get("sheriff", -1))
	match phase:
		"market":
			if int(view.get("market", {}).get("current", -1)) == my_index:
				return {
					"type": "market",
					"set_aside": counts_array(),
					"take_pile_0": 0,
					"take_pile_1": 0,
					"discard_pile": 0,
				}
		"load":
			if my_index != sheriff:
				var me: Dictionary = view.get("players", [])[my_index]
				if not bool(me.get("bag_locked", true)):
					var hand: Array = me.get("hand", [])
					for type in range(hand.size()):
						if int(hand[type]) > 0:
							var cards := counts_array()
							cards[type] = 1
							return {"type": "load_bag", "cards": cards}
		"declaration":
			if int(view.get("declaration", {}).get("current", -1)) == my_index:
				var me: Dictionary = view.get("players", [])[my_index]
				return {
					"type": "declare",
					"goods": 0,
					"count": int(me.get("bag_count", 0)),
				}
		"inspection":
			if my_index == sheriff:
				var inspection: Dictionary = view.get("inspection", {})
				var target := int(inspection.get("target", -1))
				if target == -1:
					var unresolved: Array = inspection.get("unresolved", [])
					if not unresolved.is_empty():
						return {"type": "select_target", "target": int(unresolved[0])}
				else:
					return {"type": "pass"}
		"round_end":
			if my_index == sheriff:
				return {"type": "end_round"}
	return {}


static func _pay_debt_action(view: Dictionary, my_index: int, pending: Dictionary) -> Dictionary:
	var me: Dictionary = view.get("players", [])[my_index]
	var stand: Array = me.get("stand", [])
	var remaining := int(pending.get("remaining", 0))
	var goods := counts_array()
	var legal_total := 0
	var legal_value := 0
	var values := [2, 3, 3, 4, 6, 7, 8, 9, 4, 6, 6, 9, 6, 9, 8]
	for type in range(4):
		legal_total += int(stand[type])
		legal_value += int(stand[type]) * values[type]
	if legal_value >= remaining:
		var covered := 0
		for type in range(3, -1, -1):
			var amount := int(stand[type])
			goods[type] = amount
			covered += amount * values[type]
			if covered >= remaining:
				break
		# Remove unneeded copies of the last selected type.
		if covered > remaining:
			var need := remaining
			goods.fill(0)
			for type in range(3, -1, -1):
				var available := int(stand[type])
				while available > 0 and need > 0:
					goods[type] += 1
					need -= values[type]
					available -= 1
				if need <= 0:
					break
	else:
		for type in range(4):
			goods[type] = int(stand[type])
		var need := remaining - legal_value
		for type in range(14, 3, -1):
			while int(stand[type]) > int(goods[type]) and need > 0:
				goods[type] += 1
				need -= values[type]
			if need <= 0:
				break
		if need > 0:
			for type in range(14, 3, -1):
				goods[type] = int(stand[type])
	return {"type": "pay_debt", "goods": goods}
