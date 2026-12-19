extends RefCounted
## Shared self-play harness for the BotBrain tests and the self-play CLI.
##
## Drives an NDHGameCore instance with BotBrain instances, one per seat.  Every
## decision receives only that seat's own filtered view, exactly like the host
## (net.gd) would pass it.  This file also contains the action-shape / payment
## legality / view-privacy assertions used by both test scripts.
##
##   const Harness = preload("res://tests/bot_play_harness.gd")
##   var catalog := Harness.parse_catalog(core)             # Dictionary
##   var result := Harness.play_game(core, catalog["types"], 4, [1,1,1,1],
##                                   [101, 102, 103, 104], {"seed": 42},
##                                   {"starting_sheriff": 0})

const BotBrain = preload("res://scripts/bot_brain.gd")

const MAX_STEPS_PER_GAME := 6000
const MAX_CONSECUTIVE_EMPTY_POLLS := 3


static func parse_json(raw: Variant) -> Dictionary:
	if raw is Dictionary:
		return raw
	var parsed: Variant = JSON.parse_string(str(raw))
	if parsed is Dictionary:
		return parsed
	return {}


static func parse_catalog(core) -> Dictionary:
	return parse_json(core.call("get_catalog"))


static func catalog_types(catalog: Dictionary) -> Array:
	var types: Variant = catalog.get("types", [])
	if types is Array:
		return types
	return []


static func legal_type_ids(types: Array) -> Array:
	var out: Array = []
	for index in range(types.size()):
		var raw: Variant = types[index]
		var def: Dictionary = raw if raw is Dictionary else {}
		if bool(def.get("legal", index < 4)):
			out.append(index)
	return out


static func _is_intlike(value: Variant) -> bool:
	if value is int:
		return true
	if value is float:
		return absf(float(value) - roundf(float(value))) < 0.0001
	return false


static func is_counts_array(value: Variant, n_types: int) -> bool:
	if not (value is Array):
		return false
	var arr: Array = value
	if arr.size() != n_types:
		return false
	for raw in arr:
		if not _is_intlike(raw):
			return false
		if float(raw) < 0.0:
			return false
	return true


static func counts_sum(value: Variant) -> int:
	var total := 0
	if value is Array:
		for raw in (value as Array):
			total += int(raw)
	return total


static func counts_values(value: Variant) -> Array:
	var out: Array = []
	if value is Array:
		for raw in (value as Array):
			out.append(int(raw))
	return out


## Returns "" when the view is a proper filtered view for `seat` (no other
## seat's private hand / bag / stand / contraband data is exposed).
static func check_view_privacy(view: Dictionary, seat: int) -> String:
	if view.is_empty():
		return "empty view"
	if int(view.get("you", -1)) != seat:
		return "view.you=%s does not match seat %d" % [str(view.get("you")), seat]
	var players_raw: Variant = view.get("players", [])
	if not (players_raw is Array):
		return "players is not an array"
	var players: Array = players_raw
	if seat < 0 or seat >= players.size():
		return "seat out of range"
	var phase := str(view.get("phase", ""))
	for index in range(players.size()):
		if index == seat:
			continue
		var raw: Variant = players[index]
		if not (raw is Dictionary):
			return "players[%d] is not an object" % index
		var other: Dictionary = raw
		if other.get("hand") != null:
			return "players[%d].hand leaked to seat %d" % [index, seat]
		if other.get("bag") != null:
			return "players[%d].bag leaked to seat %d" % [index, seat]
		if other.get("hand_count") != null:
			return "players[%d].hand_count leaked to seat %d" % [index, seat]
		if other.get("bag_count") != null:
			return "players[%d].bag_count leaked to seat %d" % [index, seat]
		if phase != "game_over":
			if other.get("stand") != null:
				return "players[%d].stand leaked to seat %d" % [index, seat]
			if other.get("contraband") != null:
				return "players[%d].contraband leaked to seat %d" % [index, seat]
		if bool(other.get("stand_revealed", false)) and phase != "game_over":
			return "players[%d].stand_revealed true for other seat" % index
	return ""


## Replicates the engine's action_pay_debt validation (for unit tests).
static func check_payment_legal(types: Array, stand: Array, remaining: int, goods: Array) -> String:
	var n := types.size()
	if not is_counts_array(goods, n):
		return "goods is not a counts array of length %d" % n
	if stand.size() != n:
		return "stand is not a counts array of length %d" % n
	for t in range(n):
		if int(goods[t]) > int(stand[t]):
			return "goods[%d]=%d exceeds stand %d" % [t, int(goods[t]), int(stand[t])]
	var legal_stand_count := 0
	var legal_selected_count := 0
	var legal_stand_value := 0
	var legal_selected_value := 0
	var contraband_stand_count := 0
	var contraband_selected_count := 0
	var contraband_selected_value := 0
	for t in range(n):
		var def: Dictionary = types[t] if types[t] is Dictionary else {}
		var is_legal := bool(def.get("legal", t < 4))
		var value := int(def.get("value", 0))
		var stand_count := int(stand[t])
		var selected_count := int(goods[t])
		if is_legal:
			legal_stand_count += stand_count
			legal_selected_count += selected_count
			legal_stand_value += stand_count * value
			legal_selected_value += selected_count * value
		else:
			contraband_stand_count += stand_count
			contraband_selected_count += selected_count
			contraband_selected_value += selected_count * value
	if legal_stand_value >= remaining:
		if contraband_selected_count > 0:
			return "contraband selected although legal goods cover the debt"
		if legal_selected_value < remaining:
			return "selected legal value %d < remaining %d" % [legal_selected_value, remaining]
	else:
		if legal_selected_count != legal_stand_count:
			return "not all legal goods selected although legal value < remaining"
		if legal_stand_value + contraband_selected_value < remaining and contraband_selected_count != contraband_stand_count:
			return "not enough value and not all contraband selected"
	return ""


## Validates the shape and local legality of one BotBrain action against the
## exact filtered view it was produced from.  Returns "" when acceptable.
static func check_action_shape(action: Dictionary, view: Dictionary, seat: int, types: Array) -> String:
	var n := types.size()
	if action.is_empty():
		return "action is empty"
	var action_type := str(action.get("type", ""))
	if action_type.is_empty():
		return "action has no type"
	var players_raw: Variant = view.get("players", [])
	if not (players_raw is Array) or seat < 0 or seat >= (players_raw as Array).size():
		return "view has no player for seat %d" % seat
	var players: Array = players_raw
	if not (players[seat] is Dictionary):
		return "players[%d] is not an object" % seat
	var me: Dictionary = players[seat]
	var phase := str(view.get("phase", ""))
	var sheriff := int(view.get("sheriff", -1))
	var legal_ids := legal_type_ids(types)

	match action_type:
		"market":
			if phase != "market":
				return "market action outside market phase"
			if int(Dictionary(view.get("market", {})).get("current", -1)) != seat:
				return "market action from non-current seat"
			var set_aside: Variant = action.get("set_aside")
			if not is_counts_array(set_aside, n):
				return "market.set_aside is not a counts array of length %d" % n
			if counts_sum(set_aside) > 5:
				return "market.set_aside has more than five cards"
			var hand := counts_values(me.get("hand", []))
			for t in range(n):
				var held := int(hand[t]) if t < hand.size() else 0
				if int((set_aside as Array)[t]) > held:
					return "market.set_aside[%d] exceeds hand" % t
			var take0 := int(action.get("take_pile_0", -1))
			var take1 := int(action.get("take_pile_1", -1))
			if take0 < 0 or take1 < 0:
				return "market negative take count"
			if take0 + take1 > counts_sum(set_aside):
				return "market takes more cards than set aside"
			var piles_raw: Variant = view.get("discard_piles", [])
			if piles_raw is Array:
				var piles: Array = piles_raw
				if piles.size() > 0 and take0 > (piles[0] as Array).size():
					return "market take_pile_0 exceeds pile size"
				if piles.size() > 1 and take1 > (piles[1] as Array).size():
					return "market take_pile_1 exceeds pile size"
			var pile_index := int(action.get("discard_pile", -1))
			if pile_index < 0 or pile_index > 1:
				return "market.discard_pile must be 0 or 1"
		"load_bag":
			if phase != "load":
				return "load_bag outside load phase"
			if seat == sheriff:
				return "sheriff tried to load a bag"
			if bool(me.get("bag_locked", true)):
				return "load_bag after the bag was already closed"
			var cards: Variant = action.get("cards")
			if not is_counts_array(cards, n):
				return "load_bag.cards is not a counts array of length %d" % n
			var total := counts_sum(cards)
			if total < 1 or total > 5:
				return "load_bag.cards total %d not in 1..5" % total
			var hand2 := counts_values(me.get("hand", []))
			for t in range(n):
				var held2 := int(hand2[t]) if t < hand2.size() else 0
				if int((cards as Array)[t]) > held2:
					return "load_bag.cards[%d] exceeds hand" % t
		"declare":
			if phase != "declaration":
				return "declare outside declaration phase"
			if int(Dictionary(view.get("declaration", {})).get("current", -1)) != seat:
				return "declare from non-current seat"
			var goods := int(action.get("goods", -1))
			if not legal_ids.has(goods):
				return "declare.goods %d is not a legal type" % goods
			var count := int(action.get("count", -1))
			var bag := counts_values(me.get("bag", []))
			var bag_total := counts_sum(bag)
			if bag_total <= 0:
				bag_total = int(me.get("bag_count", 0))
			if count != bag_total:
				return "declare.count %d != bag size %d" % [count, bag_total]
			if count < 1:
				return "declare.count must be >= 1"
		"select_target":
			if phase != "inspection":
				return "select_target outside inspection"
			if seat != sheriff:
				return "select_target from non-sheriff"
			var inspection: Dictionary = view.get("inspection", {})
			if int(inspection.get("target", -1)) != -1:
				return "select_target while a target is already selected"
			var target := int(action.get("target", -1))
			if target < 0 or target >= players.size() or target == sheriff:
				return "select_target.target %d invalid" % target
			var unresolved_raw: Variant = inspection.get("unresolved", [])
			if not (unresolved_raw is Array):
				return "select_target: inspection.unresolved is not an array"
			var unresolved_ints: Array = []
			for raw_unresolved in (unresolved_raw as Array):
				unresolved_ints.append(int(raw_unresolved))
			if not unresolved_ints.has(target):
				return "select_target.target %d is not unresolved" % target
		"offer":
			if phase != "inspection":
				return "offer outside inspection"
			var inspection2: Dictionary = view.get("inspection", {})
			var target2 := int(inspection2.get("target", -1))
			if target2 != seat:
				return "offer from a seat that is not the current target"
			var gold: Variant = action.get("gold", 0)
			if not _is_intlike(gold) or int(gold) < 0:
				return "offer.gold must be a non-negative integer"
			if int(gold) > int(me.get("gold", 0)):
				return "offer.gold exceeds the merchant's gold"
			var stand_goods: Variant = action.get("stand_goods")
			var bag_goods: Variant = action.get("bag_goods")
			if not is_counts_array(stand_goods, n):
				return "offer.stand_goods is not a counts array of length %d" % n
			if not is_counts_array(bag_goods, n):
				return "offer.bag_goods is not a counts array of length %d" % n
			var own_stand := counts_values(me.get("stand", []))
			for t in range(n):
				var available := int(own_stand[t]) if t < own_stand.size() else 0
				if int((stand_goods as Array)[t]) > available:
					return "offer.stand_goods[%d] exceeds own stand" % t
			var declaration_raw: Variant = me.get("declaration")
			if not (declaration_raw is Dictionary):
				return "offer before declaring"
			var declared_count := int((declaration_raw as Dictionary).get("count", 0))
			if counts_sum(bag_goods) > declared_count:
				return "offer.bag_goods total %d > declared count %d" % [counts_sum(bag_goods), declared_count]
		"accept_offer":
			if phase != "inspection":
				return "accept_offer outside inspection"
			if seat != sheriff:
				return "accept_offer from non-sheriff"
			var inspection3: Dictionary = view.get("inspection", {})
			if int(inspection3.get("target", -1)) == -1:
				return "accept_offer without a selected target"
			var offer3: Variant = inspection3.get("offer")
			if not (offer3 is Dictionary) or not bool((offer3 as Dictionary).get("active", false)):
				return "accept_offer without an active offer"
		"inspect":
			if phase != "inspection":
				return "inspect outside inspection"
			if seat != sheriff:
				return "inspect from non-sheriff"
			if int(Dictionary(view.get("inspection", {})).get("target", -1)) == -1:
				return "inspect without a selected target"
			var pile := int(action.get("discard_pile", -1))
			if pile < 0 or pile > 1:
				return "inspect.discard_pile must be 0 or 1"
		"pass":
			if phase != "inspection":
				return "pass outside inspection"
			if seat != sheriff:
				return "pass from non-sheriff"
			if int(Dictionary(view.get("inspection", {})).get("target", -1)) == -1:
				return "pass without a selected target"
		"cancel_target":
			if phase != "inspection":
				return "cancel_target outside inspection"
			if seat != sheriff:
				return "cancel_target from non-sheriff"
			if int(Dictionary(view.get("inspection", {})).get("target", -1)) == -1:
				return "cancel_target without a selected target"
		"pay_debt":
			var pending_raw: Variant = view.get("pending")
			if not (pending_raw is Dictionary):
				return "pay_debt without pending"
			var pending: Dictionary = pending_raw
			if not bool(pending.get("active", false)):
				return "pay_debt while pending is inactive"
			if int(pending.get("debtor", -1)) != seat:
				return "pay_debt from non-debtor"
			var own_stand := counts_values(me.get("stand", []))
			var goods_raw: Variant = action.get("goods")
			if not is_counts_array(goods_raw, n):
				return "pay_debt.goods is not a counts array of length %d" % n
			var pay_error := check_payment_legal(types, own_stand, int(pending.get("remaining", 0)), goods_raw)
			if not pay_error.is_empty():
				return "pay_debt: " + pay_error
		"end_round":
			if phase != "round_end":
				return "end_round outside round_end"
			if seat != sheriff:
				return "end_round from non-sheriff"
		_:
			return "unknown action type: %s" % action_type
	return ""


static func _new_stats() -> Dictionary:
	return {
		"actions": {},
		"phases": {},
		"bags_by_size": {},
		"offers": 0,
		"nonzero_offers": 0,
		"zero_offers": 0,
		"gold_offered": 0,
		"stand_goods_offered": 0,
		"bag_goods_promised": 0,
		"inspections": 0,
		"truthful_inspections": 0,
		"lies_found": 0,
		"passes": 0,
		"bribed_passes": 0,
		"free_passes": 0,
		"fines": 0,
		"compensation": 0,
		"debts_paid": 0,
		"declarations": 0,
		"declared_truthful": 0,
		"declared_lies": 0,
		"target_selections": 0,
		"royal_cards_inspected": 0,
	}


static func _bump(counter: Dictionary, key: Variant, amount: int = 1) -> void:
	counter[key] = int(counter.get(key, 0)) + amount


static func _consume_log_events(post_view: Dictionary, seen_log_size: int, stats: Dictionary) -> int:
	var log_raw: Variant = post_view.get("log", [])
	if not (log_raw is Array):
		return seen_log_size
	var log_arr: Array = log_raw
	var start := mini(seen_log_size, log_arr.size())
	for index in range(start, log_arr.size()):
		var raw: Variant = log_arr[index]
		if not (raw is Dictionary):
			continue
		var event: Dictionary = raw
		match str(event.get("event", "")):
			"bag_inspected":
				stats["inspections"] = int(stats["inspections"]) + 1
				if bool(event.get("truthful", false)):
					stats["truthful_inspections"] = int(stats["truthful_inspections"]) + 1
				else:
					stats["lies_found"] = int(stats["lies_found"]) + 1
				stats["fines"] = int(stats["fines"]) + int(event.get("fine", 0))
				stats["compensation"] = int(stats["compensation"]) + int(event.get("compensation", 0))
				var contents: Variant = event.get("contents", [])
				if contents is Array:
					for type_index in range(8, (contents as Array).size()):
						stats["royal_cards_inspected"] = int(stats["royal_cards_inspected"]) + int((contents as Array)[type_index])
			"bag_passed":
				stats["passes"] = int(stats["passes"]) + 1
				if bool(event.get("bribed", false)):
					stats["bribed_passes"] = int(stats["bribed_passes"]) + 1
				else:
					stats["free_passes"] = int(stats["free_passes"]) + 1
			"debt_paid":
				stats["debts_paid"] = int(stats["debts_paid"]) + 1
			"declared":
				stats["declarations"] = int(stats["declarations"]) + 1
			"target_selected":
				stats["target_selections"] = int(stats["target_selections"]) + 1
	return log_arr.size()


## Plays one complete game to `game_over` with BotBrain seats.
##
## `difficulties` and `brain_seeds` are per-seat arrays.  `config_extra` is
## merged into the start_game config (e.g. {"use_royal_goods": true}).
## `options` supports: seed (int), starting_sheriff (int), check_readonly (bool),
## max_steps (int), record_trace (bool).
static func play_game(core, types: Array, player_count: int, difficulties: Array, brain_seeds: Array, config_extra: Dictionary = {}, options: Dictionary = {}) -> Dictionary:
	var started_ms := Time.get_ticks_msec()
	var stats := _new_stats()
	var result := {
		"ok": false,
		"error": "",
		"players": player_count,
		"difficulties": difficulties.duplicate(),
		"seed": int(options.get("seed", 0)),
		"steps": 0,
		"elapsed_ms": 0,
		"stats": stats,
		"trace_hash": "",
		"trace_length": 0,
		"winners": [],
		"scoreboard": [],
		"rounds_played": 0,
		"total_rounds": 0,
		"started": false,
		"final_gold": [],
	}
	if types.is_empty():
		result["error"] = "empty catalog types"
		return result
	if player_count < 3 or player_count > 5:
		result["error"] = "player_count must be 3..5"
		return result

	var names: Array = []
	for index in range(player_count):
		names.append("AI-%d" % (index + 1))
	var config := {
		"players": names,
		"seed": int(options.get("seed", 1)),
		"starting_sheriff": int(options.get("starting_sheriff", 0)),
	}
	for key in config_extra.keys():
		config[key] = config_extra[key]
	var start_result := parse_json(core.call("start_game", JSON.stringify(config)))
	if not bool(start_result.get("ok", false)):
		result["error"] = "start_game failed: %s" % str(start_result.get("error", start_result))
		result["elapsed_ms"] = Time.get_ticks_msec() - started_ms
		return result
	result["started"] = true

	var brains: Array = []
	for index in range(player_count):
		var seat_difficulty := int(difficulties[index]) if index < difficulties.size() else 1
		var seat_seed := int(brain_seeds[index]) if index < brain_seeds.size() else (991 + index * 7919)
		brains.append(BotBrain.new(types, seat_difficulty, seat_seed))

	var max_steps := int(options.get("max_steps", MAX_STEPS_PER_GAME))
	var check_readonly := bool(options.get("check_readonly", false))
	var record_trace := bool(options.get("record_trace", false))
	var trace_parts: PackedStringArray = PackedStringArray()
	var error := ""
	var steps := 0
	var game_over_view: Dictionary = {}
	var last_log_size := 0
	var empty_polls := 0
	var seat_bags: Dictionary = {}

	var initial_view := parse_json(core.call("get_view", 0))
	if initial_view.is_empty():
		result["error"] = "get_view(0) failed after start_game"
		result["elapsed_ms"] = Time.get_ticks_msec() - started_ms
		return result
	last_log_size = (initial_view.get("log", []) as Array).size() if initial_view.get("log", []) is Array else 0
	result["total_rounds"] = int(initial_view.get("total_rounds", 0))
	var options_raw: Variant = initial_view.get("options")
	if options_raw is Dictionary:
		result["options"] = (options_raw as Dictionary).duplicate(true)
	var view_error := check_view_privacy(initial_view, 0)
	if not view_error.is_empty():
		error = "initial view privacy: " + view_error

	while error.is_empty() and steps < max_steps:
		var peek := parse_json(core.call("get_view", 0))
		if str(peek.get("phase", "")) == "game_over":
			game_over_view = peek
			break
		if str(peek.get("phase", "")).is_empty():
			error = "get_view(0) returned no phase at step %d" % steps
			break
		var acted := false
		# Same order the host uses in net.gd: lowest seat index first.
		for seat in range(player_count):
			var view := parse_json(core.call("get_view", seat))
			if view.is_empty():
				error = "get_view(%d) failed at step %d" % [seat, steps]
				break
			var privacy_error := check_view_privacy(view, seat)
			if not privacy_error.is_empty():
				error = "step %d seat %d view privacy: %s" % [steps, seat, privacy_error]
				break
			var before_text := ""
			if check_readonly:
				before_text = JSON.stringify(view)
			var action: Dictionary = brains[seat].decide(view, seat)
			if check_readonly and JSON.stringify(view) != before_text:
				error = "step %d seat %d: decide() mutated the view" % [steps, seat]
				break
			if action.is_empty():
				continue
			var shape_error := check_action_shape(action, view, seat, types)
			if not shape_error.is_empty():
				error = "step %d seat %d action %s: %s" % [steps, seat, JSON.stringify(action), shape_error]
				break
			var phase_before := str(view.get("phase", ""))
			var action_type := str(action.get("type", ""))
			# No-repeat guarantee for a merchant's offer in the same negotiation state.
			if action_type == "offer":
				var second_look: Dictionary = brains[seat].decide(view, seat)
				if not second_look.is_empty():
					error = "step %d seat %d: target repeated / spammed an offer in the same state (%s)" % [steps, seat, JSON.stringify(second_look)]
					break
			var apply_result := parse_json(core.call("apply_action", seat, JSON.stringify(action)))
			if not bool(apply_result.get("ok", false)):
				error = "step %d seat %d action %s rejected: %s" % [steps, seat, JSON.stringify(action), str(apply_result.get("error", apply_result))]
				break
			# Record stats from the action itself.
			_bump(stats["actions"], action_type)
			_bump(stats["phases"], phase_before)
			if action_type == "load_bag":
				var loaded_cards: Array = counts_values(action.get("cards", []))
				seat_bags[seat] = loaded_cards
				_bump(stats["bags_by_size"], counts_sum(loaded_cards))
			elif action_type == "declare":
				# Direct honesty measure: does the declaration match the real bag?
				var bag_cards: Array = seat_bags.get(seat, [])
				var declared_type := int(action.get("goods", -1))
				var declared_count := int(action.get("count", 0))
				var truthful_declaration := declared_count == counts_sum(bag_cards)
				if truthful_declaration:
					for type_index in range(types.size()):
						var expected := int(bag_cards[type_index]) if type_index < bag_cards.size() else 0
						if type_index == declared_type:
							if expected != declared_count:
								truthful_declaration = false
								break
						elif expected != 0:
							truthful_declaration = false
							break
				if truthful_declaration:
					stats["declared_truthful"] = int(stats["declared_truthful"]) + 1
				else:
					stats["declared_lies"] = int(stats["declared_lies"]) + 1
			elif action_type == "offer":
				stats["offers"] = int(stats["offers"]) + 1
				var nonzero := int(action.get("gold", 0)) > 0 or counts_sum(action.get("stand_goods", [])) > 0 or counts_sum(action.get("bag_goods", [])) > 0
				if nonzero:
					stats["nonzero_offers"] = int(stats["nonzero_offers"]) + 1
					stats["gold_offered"] = int(stats["gold_offered"]) + int(action.get("gold", 0))
					stats["stand_goods_offered"] = int(stats["stand_goods_offered"]) + counts_sum(action.get("stand_goods", []))
					stats["bag_goods_promised"] = int(stats["bag_goods_promised"]) + counts_sum(action.get("bag_goods", []))
				else:
					stats["zero_offers"] = int(stats["zero_offers"]) + 1
			var post_view := parse_json(core.call("get_view", seat))
			last_log_size = _consume_log_events(post_view, last_log_size, stats)
			steps += 1
			acted = true
			if record_trace:
				trace_parts.append("%s|%s" % [phase_before, JSON.stringify(action)])
			break
		if not error.is_empty():
			break
		if not acted:
			empty_polls += 1
			if empty_polls >= MAX_CONSECUTIVE_EMPTY_POLLS:
				var players_raw: Variant = peek.get("players", [])
				var detail := "phase=%s round=%s sheriff=%s market_current=%s declaration_current=%s target=%s pending=%s" % [
					str(peek.get("phase", "")), str(peek.get("round", "")), str(peek.get("sheriff", "")),
					str(Dictionary(peek.get("market", {})).get("current", "")), str(Dictionary(peek.get("declaration", {})).get("current", "")),
					str(Dictionary(peek.get("inspection", {})).get("target", "")), str(peek.get("pending")),
				]
				error = "STUCK at step %d: no seat returned an action for %d polls (%s)" % [steps, empty_polls, detail]
				break
		else:
			empty_polls = 0

	result["steps"] = steps
	result["elapsed_ms"] = Time.get_ticks_msec() - started_ms
	result["trace_length"] = trace_parts.size()
	if record_trace:
		result["trace_hash"] = str("\n".join(trace_parts).hash())
	if error.is_empty() and game_over_view.is_empty():
		game_over_view = parse_json(core.call("get_view", 0))
		if str(game_over_view.get("phase", "")) != "game_over":
			error = "did not reach game_over within %d steps (phase=%s)" % [max_steps, str(game_over_view.get("phase", ""))]
	result["error"] = error
	if not error.is_empty():
		return result

	# Final-state assertions.
	var game_over_raw: Variant = game_over_view.get("game_over")
	if not (game_over_raw is Dictionary):
		result["error"] = "game_over view has no game_over object"
		return result
	var game_over: Dictionary = game_over_raw
	var scoreboard_raw: Variant = game_over.get("scoreboard", [])
	var winners_raw: Variant = game_over.get("winners", [])
	if not (scoreboard_raw is Array) or (scoreboard_raw as Array).size() != player_count:
		result["error"] = "scoreboard must have %d rows, got %s" % [player_count, str((scoreboard_raw as Array).size() if scoreboard_raw is Array else scoreboard_raw)]
		return result
	if not (winners_raw is Array) or (winners_raw as Array).is_empty():
		result["error"] = "game_over.winners is empty"
		return result
	result["winners"] = (winners_raw as Array).duplicate()
	result["scoreboard"] = (scoreboard_raw as Array).duplicate(true)
	result["rounds_played"] = int(game_over_view.get("round", 0))
	var final_gold: Array = []
	var royal_final := 0
	var players_final: Array = game_over_view.get("players", [])
	for index in range(player_count):
		var row: Dictionary = players_final[index] if index < players_final.size() and players_final[index] is Dictionary else {}
		final_gold.append(int(row.get("gold", -1)))
		var final_stand: Variant = row.get("stand")
		if final_stand is Array:
			for type_index in range(8, (final_stand as Array).size()):
				royal_final += int((final_stand as Array)[type_index])
	result["final_gold"] = final_gold
	result["royal_in_final_stands"] = royal_final

	# While game_over, every seat must return {} (and view privacy must hold for a
	# revealed final view: other stands are allowed only now).
	for seat in range(player_count):
		var over_view := parse_json(core.call("get_view", seat))
		var over_action: Dictionary = brains[seat].decide(over_view, seat)
		if not over_action.is_empty():
			result["error"] = "seat %d returned an action at game_over: %s" % [seat, JSON.stringify(over_action)]
			return result

	# Every bag in every round must have been resolved exactly once.
	var total_bags := (player_count - 1) * int(game_over_view.get("total_rounds", 0))
	var resolved_bags := int(stats["inspections"]) + int(stats["passes"])
	if resolved_bags != total_bags:
		result["error"] = "resolved %d bags but expected %d" % [resolved_bags, total_bags]
		return result
	if int(stats["truthful_inspections"]) + int(stats["lies_found"]) != int(stats["inspections"]):
		result["error"] = "inspection truth/lie counters do not add up"
		return result
	if int(stats["bribed_passes"]) + int(stats["free_passes"]) != int(stats["passes"]):
		result["error"] = "bribe/free pass counters do not add up"
		return result
	if int(stats["declared_truthful"]) + int(stats["declared_lies"]) != total_bags:
		result["error"] = "declared %d bags but expected %d" % [int(stats["declared_truthful"]) + int(stats["declared_lies"]), total_bags]
		return result
	result["ok"] = true
	return result
