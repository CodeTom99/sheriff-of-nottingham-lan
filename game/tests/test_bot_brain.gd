extends SceneTree
## BotBrain headless test suite (main CI entry).
##
##   & '.\tools\godot\Godot_v4.8-stable_win64_console.exe' --headless --path '.\game' `
##       --script 'res://tests/test_bot_brain.gd'
##   exit code 0 = all checks passed, 1 = failure.
##
## Coverage:
##   1. Synthetic unit tests for every BotBrain action shape (market, load_bag,
##      declare, select_target, offer, accept_offer, inspect, pass,
##      cancel_target, pay_debt, end_round), counts-array lengths, turn/phase
##      guards, view privacy, view non-mutation, no repeated offers and the
##      minimal legal debt-payment selection (including Royal Goods values).
##   2. Full self-play on 3 / 4 / 5 players x all six difficulties (0 easy,
##      1 normal, 2 hard, 3 master, 4 gambler, 5 good guy), with every seat
##      driven by its own BotBrain and each decision receiving only that seat's
##      filtered view.  Checks: every apply_action is accepted, the game
##      reaches game_over, no stuck state, all phases/actions are exercised,
##      bags are resolved once, all bag sizes 1..5 occur, arrays have the
##      catalog's type count, and every game was reproducible.
##   3. If the catalog has 15 types (Royal Goods core), a second suite runs with
##      use_royal_goods=true + hand_size=7 + remove_random=10 and asserts that
##      Royal cards actually reach final stands.
##   4. Mixed-difficulty tables (all six tiers share games) for both suites, a
##      same-seed deterministic replay check (mixed master/gambler/good-guy
##      seats), a different-seed divergence check, and a per-tier behaviour
##      table (honesty, bag size, offer/bribe/inspection rates, score) showing
##      the new personalities are actually observable.

const Harness = preload("res://tests/bot_play_harness.gd")
const BotBrain = preload("res://scripts/bot_brain.gd")

const BASE_SEEDS := [2026, 2027]
const PLAYER_COUNTS := [3, 4, 5]
const DIFFICULTIES := [0, 1, 2, 3, 4, 5]
const DIFFICULTY_LABELS := ["easy", "normal", "hard", "master", "gambler", "good_guy"]
const MIXED_SEATS := {
	3: [0, 1, 3],
	4: [2, 3, 4, 5],
	5: [0, 1, 2, 3, 4],
}

var _failures: Array = []
var _checks := 0


func _initialize() -> void:
	call_deferred("_run")


func _finish(started_ms: int, games: int, steps: int) -> void:
	var elapsed := Time.get_ticks_msec() - started_ms
	if _failures.is_empty():
		print("BOT_BRAIN_TEST RESULT PASS checks=%d games=%d steps=%d elapsed_ms=%d" % [_checks, games, steps, elapsed])
		quit(0)
	else:
		print("BOT_BRAIN_TEST RESULT FAIL checks=%d failures=%d games=%d steps=%d elapsed_ms=%d" % [_checks, _failures.size(), games, steps, elapsed])
		for raw in _failures:
			print("  FAILURE: ", str(raw))
		quit(1)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)
		print("CHECK FAIL: ", message)


func _run() -> void:
	var started_ms := Time.get_ticks_msec()
	print("BOT_BRAIN_TEST start catalog / unit / self-play")
	if not ClassDB.class_exists("NDHGameCore"):
		print("BOT_BRAIN_TEST FAIL: NDHGameCore is not registered (native extension missing?)")
		quit(1)
		return
	var core = ClassDB.instantiate("NDHGameCore")
	var catalog := Harness.parse_catalog(core)
	var types := Harness.catalog_types(catalog)
	var legal_ids := Harness.legal_type_ids(types)
	var royal_supported := types.size() >= 15
	print("BOT_BRAIN_TEST catalog_types=%d legal_types=%s royal_supported=%s" % [types.size(), str(legal_ids), str(royal_supported)])
	_check(types.size() >= 8, "catalog must expose at least the 8 base types")
	_check(legal_ids.size() == 4, "catalog must expose exactly 4 legal goods types")
	_check(types.size() == 15 if royal_supported else true, "Royal-capable catalog should have 15 types")
	if not _failures.is_empty():
		_finish(started_ms, 0, 0)
		return

	_run_shape_unit_tests(core, types, legal_ids)
	_run_payment_unit_tests(types)
	var summary := _run_selfplay_suites(core, types, royal_supported)
	_run_determinism_test(core, types)
	_finish(started_ms, int(summary.get("games", 0)), int(summary.get("steps", 0)))


# ---------------------------------------------------------------------------
# Helpers for synthetic views
# ---------------------------------------------------------------------------


func _zero(n: int) -> Array:
	var out: Array = []
	out.resize(n)
	out.fill(0)
	return out


func _counts(n: int, spec: Dictionary) -> Array:
	var out := _zero(n)
	for raw_key in spec.keys():
		var key := int(raw_key)
		if key >= 0 and key < n:
			out[key] = int(spec[raw_key])
	return out


func _type_value(types: Array, t: int) -> int:
	var raw: Variant = types[t] if t >= 0 and t < types.size() else {}
	if raw is Dictionary:
		return int((raw as Dictionary).get("value", 0))
	return 0


func _type_legal(types: Array, t: int) -> bool:
	var raw: Variant = types[t] if t >= 0 and t < types.size() else {}
	if raw is Dictionary:
		return bool((raw as Dictionary).get("legal", t < 4))
	return t < 4


func _base_players(types: Array) -> Array:
	var n := types.size()
	var players: Array = []
	for index in range(3):
		players.append({
			"id": index, "name": "P%d" % (index + 1), "gold": 50, "is_sheriff": false,
			"bag_locked": false, "resolved": false, "passed": false, "inspected": false,
			"declaration": null, "legal": [0, 0, 0, 0], "legal_count": 0, "contraband_count": 0,
			"stand_revealed": false, "stand": null, "hand": null, "hand_count": null,
			"bag": null, "bag_count": null,
		})
	return players


func _market_view(types: Array) -> Dictionary:
	var n := types.size()
	var players := _base_players(types)
	players[1]["hand"] = _counts(n, {0: 2, 1: 1, 2: 1, 6: 2})
	players[1]["hand_count"] = 6
	return {
		"you": 1, "phase": "market", "round": 1, "sheriff": 0, "player_count": 3,
		"players": players,
		"market": {"queue": [1, 2], "position": 0, "current": 1},
		"discard_piles": [[6, 0, 1], [3, 2]],
		"log": [],
	}


func _load_view(types: Array) -> Dictionary:
	var n := types.size()
	var players := _base_players(types)
	players[1]["hand"] = _counts(n, {0: 2, 1: 2, 6: 2})
	players[1]["hand_count"] = 6
	return {
		"you": 1, "phase": "load", "round": 1, "sheriff": 0, "player_count": 3,
		"players": players, "log": [],
		"options": {"use_royal_goods": types.size() >= 15, "hand_size": 6, "remove_random": 0},
	}


func _declaration_view(types: Array) -> Dictionary:
	var n := types.size()
	var players := _base_players(types)
	players[1]["hand"] = _zero(n)
	players[1]["bag"] = _counts(n, {0: 2, 1: 1})
	players[1]["bag_count"] = 3
	players[1]["bag_locked"] = true
	players[1]["declaration"] = {"goods": 0, "count": 3}
	return {
		"you": 1, "phase": "declaration", "round": 1, "sheriff": 0, "player_count": 3,
		"players": players, "log": [],
		"declaration": {"queue": [1, 2], "position": 0, "current": 1},
	}


func _inspection_view(types: Array, sheriff: int, target: int, offer: Variant, unresolved: Array) -> Dictionary:
	var n := types.size()
	var players := _base_players(types)
	for index in range(players.size()):
		var row: Dictionary = players[index]
		row["is_sheriff"] = index == sheriff
		row["bag_locked"] = true
		row["declaration"] = {"goods": 0, "count": 2}
		row["gold"] = 50
		if index != sheriff:
			row["stand"] = _zero(n)
			row["hand"] = _zero(n)
			row["bag"] = _counts(n, {0: 1, 6: 1})
			row["bag_count"] = 2
			row["hand_count"] = 0
	return {
		"you": sheriff, "phase": "inspection", "round": 1, "sheriff": sheriff, "player_count": 3,
		"players": players, "log": [],
		"inspection": {"target": target, "unresolved": unresolved, "offer": offer},
		"pending": null,
	}


func _target_offer_view(types: Array) -> Dictionary:
	var n := types.size()
	var players := _base_players(types)
	players[0]["is_sheriff"] = true
	players[0]["gold"] = 50
	players[1]["gold"] = 20
	players[1]["stand"] = _zero(n)
	players[1]["hand"] = _zero(n)
	players[1]["bag"] = _counts(n, {0: 1, 6: 1})
	players[1]["bag_count"] = 2
	players[1]["bag_locked"] = true
	players[1]["declaration"] = {"goods": 0, "count": 2}
	players[2]["declaration"] = {"goods": 1, "count": 2}
	return {
		"you": 1, "phase": "inspection", "round": 1, "sheriff": 0, "player_count": 3,
		"players": players, "log": [],
		"inspection": {"target": 1, "unresolved": [1, 2], "offer": null},
		"pending": null,
	}


func _round_end_view(types: Array, sheriff: int = 2) -> Dictionary:
	var players := _base_players(types)
	players[sheriff]["is_sheriff"] = true
	return {
		"you": sheriff, "phase": "round_end", "round": 1, "sheriff": sheriff, "player_count": 3,
		"players": players, "log": [], "pending": null,
	}


func _pending_view(n: int, stand: Array, remaining: int, debtor: int = 0) -> Dictionary:
	var players: Array = []
	for index in range(3):
		players.append({
			"id": index, "gold": 0, "stand": stand if index == debtor else _zero(n),
			"declaration": null, "bag": null, "hand": null,
		})
	return {
		"you": debtor, "phase": "inspection", "round": 1, "sheriff": (debtor + 1) % 3,
		"player_count": 3, "players": players,
		"pending": {
			"active": true, "debtor": debtor, "creditor": (debtor + 1) % 3, "remaining": remaining,
			"purpose": "inspection_fine", "target": debtor,
		},
		"log": [],
	}


# ---------------------------------------------------------------------------
# 1. Synthetic shape / guard unit tests
# ---------------------------------------------------------------------------


func _run_shape_unit_tests(core, types: Array, legal_ids: Array) -> void:
	var n := types.size()
	var before := JSON.stringify(types)
	var normal := BotBrain.new(types, BotBrain.NORMAL, 7001)
	var hard := BotBrain.new(types, BotBrain.HARD, 7002)
	_check(types.size() == n and JSON.stringify(types) == before, "constructor must not mutate card_defs")
	_check(int(normal.difficulty) == 1 and int(hard.difficulty) == 2, "constructor stores difficulty")
	_check(int(normal.n_types) == n, "constructor records n_types from card_defs")
	_check(int(BotBrain.new(types, 99, 1).difficulty) == BotBrain.GOOD_GUY, "difficulty above 5 clamps to GOOD_GUY")
	_check(int(BotBrain.new(types, -7, 1).difficulty) == BotBrain.EASY, "negative difficulty clamps to EASY")
	_check(BotBrain.MASTER == 3 and BotBrain.GAMBLER == 4 and BotBrain.GOOD_GUY == 5, "new tier constants are 3/4/5")
	_check(BotBrain.DIFFICULTY_NAMES.size() == 6 and str(BotBrain.DIFFICULTY_NAMES[3]) == "大师" and str(BotBrain.DIFFICULTY_NAMES[4]) == "赌徒" and str(BotBrain.DIFFICULTY_NAMES[5]) == "老好人", "DIFFICULTY_NAMES exposes the six lobby labels")

	# market (current seat only)
	var market_view := _market_view(types)
	var before_market := JSON.stringify(market_view)
	var market_action: Dictionary = normal.decide(market_view, 1)
	_check(JSON.stringify(market_view) == before_market, "decide() must not mutate the view (market)")
	_check(str(market_action.get("type", "")) == "market", "market current seat returns a market action")
	_check(Harness.check_action_shape(market_action, market_view, 1, types) == "", "market action shape: %s" % Harness.check_action_shape(market_action, market_view, 1, types))
	_check(normal.decide(market_view, 0).is_empty(), "market non-current seat must wait")
	_check(normal.decide(market_view, 2).is_empty(), "market non-current seat / other view must wait")

	# load_bag
	var load_view := _load_view(types)
	var load_action: Dictionary = normal.decide(load_view, 1)
	_check(str(load_action.get("type", "")) == "load_bag", "load phase unlocked merchant returns load_bag")
	_check(Harness.check_action_shape(load_action, load_view, 1, types) == "", "load_bag action shape: %s" % Harness.check_action_shape(load_action, load_view, 1, types))
	_check(normal.decide(load_view, 0).is_empty(), "sheriff does not load a bag")
	_check(normal.decide(load_view, 2).is_empty(), "other seat waits during load")

	# declare
	var declaration_view := _declaration_view(types)
	var declare_action: Dictionary = normal.decide(declaration_view, 1)
	_check(str(declare_action.get("type", "")) == "declare", "declaration current seat returns declare")
	_check(Harness.check_action_shape(declare_action, declaration_view, 1, types) == "", "declare action shape: %s" % Harness.check_action_shape(declare_action, declaration_view, 1, types))
	_check(legal_ids.has(int(declare_action.get("goods", -1))), "declare.goods must be a legal catalog type")
	_check(int(declare_action.get("count", -1)) == 3, "declare.count equals own bag size")
	_check(normal.decide(declaration_view, 2).is_empty(), "declaration non-current seat waits")

	# select_target
	var select_view := _inspection_view(types, 0, -1, null, [1, 2])
	var select_action: Dictionary = hard.decide(select_view, 0)
	_check(str(select_action.get("type", "")) == "select_target", "sheriff picks a target when target == -1")
	_check(Harness.check_action_shape(select_action, select_view, 0, types) == "", "select_target action shape: %s" % Harness.check_action_shape(select_action, select_view, 0, types))
	_check(int(select_action.get("target", -1)) in [1, 2], "select_target must pick an unresolved merchant")
	_check(hard.decide(select_view, 1).is_empty(), "merchant does not select targets")
	var empty_inspection := _inspection_view(types, 0, -1, null, [])
	_check(hard.decide(empty_inspection, 0).is_empty(), "sheriff waits when no bag is unresolved")

	# offer: smuggling bag -> explicit formal offer with all counts arrays
	var offer_view := _target_offer_view(types)
	var offer_before := JSON.stringify(offer_view)
	var offer_action: Dictionary = hard.decide(offer_view, 1)
	_check(JSON.stringify(offer_view) == offer_before, "decide() must not mutate the view (offer)")
	_check(str(offer_action.get("type", "")) == "offer", "targeted merchant returns an offer action")
	_check(Harness.check_action_shape(offer_action, offer_view, 1, types) == "", "offer action shape: %s" % Harness.check_action_shape(offer_action, offer_view, 1, types))
	_check((offer_action.get("stand_goods", []) as Array).size() == n, "offer.stand_goods length == catalog type count")
	_check((offer_action.get("bag_goods", []) as Array).size() == n, "offer.bag_goods length == catalog type count")
	var _again: Dictionary = hard.decide(offer_view, 1)
	_check(_again.is_empty(), "target must not repeat/spam its offer in the same negotiation state")
	# Simulate cancel + re-selection (log grows): a fresh offer is allowed again.
	offer_view["log"] = [{"event": "target_selected", "sheriff": 0, "target": 1}]
	var _reoffer: Dictionary = hard.decide(offer_view, 1)
	_check(not _reoffer.is_empty() and str(_reoffer.get("type", "")) == "offer", "target may offer again after the state changes (cancel + re-select)")
	# While an active offer is on the table the target waits for the sheriff.
	offer_view["inspection"]["offer"] = {"active": true, "gold": 1, "stand_goods": _zero(n), "bag_goods": _zero(n)}
	_check(hard.decide(offer_view, 1).is_empty(), "target waits while its active offer is on the table")
	# Truthful bag -> explicit all-zero offer (legal, leaves view.inspection.offer empty).
	var truth_view := _target_offer_view(types)
	truth_view["players"][1]["bag"] = _counts(n, {0: 2})
	truth_view["players"][1]["bag_count"] = 2
	var truth_offer: Dictionary = hard.decide(truth_view, 1)
	_check(str(truth_offer.get("type", "")) == "offer", "truthful merchant still answers with a (zero) offer action")
	_check(Harness.check_action_shape(truth_offer, truth_view, 1, types) == "", "zero offer shape is legal: %s" % Harness.check_action_shape(truth_offer, truth_view, 1, types))
	_check(int(truth_offer.get("gold", -1)) == 0 and Harness.counts_sum(truth_offer.get("stand_goods", [])) == 0 and Harness.counts_sum(truth_offer.get("bag_goods", [])) == 0, "truthful merchant submits an all-zero offer")

	# accept_offer
	var accept_view := _inspection_view(types, 0, 2, {
		"active": true, "gold": 40, "stand_goods": _zero(n), "bag_goods": _zero(n),
	}, [2])
	var accept_action: Dictionary = hard.decide(accept_view, 0)
	_check(str(accept_action.get("type", "")) == "accept_offer", "sheriff accepts a very generous offer")
	_check(Harness.check_action_shape(accept_action, accept_view, 0, types) == "", "accept_offer action shape: %s" % Harness.check_action_shape(accept_action, accept_view, 0, types))
	_check(hard.decide(accept_view, 1).is_empty(), "non-sheriff does not accept offers")

	# inspect / pass when no offer exists
	var no_offer_view := _inspection_view(types, 0, 2, null, [2])
	no_offer_view["players"][2]["declaration"] = {"goods": 3, "count": 5}
	no_offer_view["players"][2]["gold"] = 3
	var first_decision: Dictionary = hard.decide(no_offer_view, 0)
	_check(first_decision.is_empty(), "sheriff waits one poll cycle for a not-yet-answered target")
	var second_decision: Dictionary = hard.decide(no_offer_view, 0)
	var second_type := str(second_decision.get("type", ""))
	_check(second_type == "inspect" or second_type == "pass", "sheriff resolves after the offer grace window (got %s)" % second_type)
	_check(Harness.check_action_shape(second_decision, no_offer_view, 0, types) == "", "inspect/pass action shape: %s" % Harness.check_action_shape(second_decision, no_offer_view, 0, types))
	_check(hard.decide(no_offer_view, 2).is_empty(), "merchant waits when not the current target")

	# cancel_target: a silent target is cancelled once when other bags are waiting
	var silent_view := _inspection_view(types, 0, 2, null, [1, 2])
	var cancel_brain := BotBrain.new(types, BotBrain.NORMAL, 8101)
	var silent_first: Dictionary = cancel_brain.decide(silent_view, 0)
	_check(silent_first.is_empty(), "sheriff gives a silent target its grace poll first")
	var silent_second: Dictionary = cancel_brain.decide(silent_view, 0)
	_check(str(silent_second.get("type", "")) == "cancel_target", "sheriff cancels a silent target when another bag is unresolved")
	_check(Harness.check_action_shape(silent_second, silent_view, 0, types) == "", "cancel_target action shape: %s" % Harness.check_action_shape(silent_second, silent_view, 0, types))
	# Only one bag left -> resolve instead of cancelling again.
	var last_bag_view := _inspection_view(types, 0, 2, null, [2])
	var last_bag_brain := BotBrain.new(types, BotBrain.NORMAL, 8102)
	last_bag_brain.decide(last_bag_view, 0)
	var last_action: Dictionary = last_bag_brain.decide(last_bag_view, 0)
	_check(str(last_action.get("type", "")) == "inspect" or str(last_action.get("type", "")) == "pass", "last unresolved bag is resolved after grace (not cancelled forever)")
	# Easy sheriff does not cancel; it resolves after grace.
	var easy_view := _inspection_view(types, 0, 2, null, [1, 2])
	var easy_brain := BotBrain.new(types, BotBrain.EASY, 8103)
	easy_brain.decide(easy_view, 0)
	var easy_action: Dictionary = easy_brain.decide(easy_view, 0)
	_check(str(easy_action.get("type", "")) == "inspect" or str(easy_action.get("type", "")) == "pass", "easy sheriff resolves instead of cancelling")

	# round_end / end_round
	var round_view := _round_end_view(types, 2)
	var end_action: Dictionary = normal.decide(round_view, 2)
	_check(str(end_action.get("type", "")) == "end_round", "sheriff returns end_round at round_end")
	_check(Harness.check_action_shape(end_action, round_view, 2, types) == "", "end_round action shape")
	_check(normal.decide(round_view, 0).is_empty(), "non-sheriff waits at round_end")

	# guards: game_over, empty view, wrong-you view, unknown phase
	var over_view := _round_end_view(types, 2)
	over_view["phase"] = "game_over"
	_check(normal.decide(over_view, 2).is_empty(), "game_over always returns {}")
	_check(normal.decide({}, 0).is_empty(), "empty view returns {}")
	var wrong_view := _market_view(types)
	_check(normal.decide(wrong_view, 2).is_empty(), "a view whose 'you' differs from my_index is rejected")
	var unknown_view: Dictionary = _market_view(types)
	unknown_view["phase"] = "some_future_phase"
	_check(normal.decide(unknown_view, 1).is_empty(), "unknown phases return {}")

	# pending debt must take priority over phase logic
	var pending_test := _pending_view(n, _counts(n, {0: 3, 1: 1, 3: 1, 6: 1}), 7)
	pending_test["phase"] = "market"
	pending_test["market"] = {"current": 0, "queue": [0, 1], "position": 0}
	var pending_action: Dictionary = normal.decide(pending_test, 0)
	_check(str(pending_action.get("type", "")) == "pay_debt", "pending debt is handled before the market phase")
	_check(normal.decide(pending_test, 1).is_empty(), "non-debtor waits while a payment is pending")

	# Every difficulty tier (0..5) must produce legal shapes on a fresh state.
	for raw_tier in range(0, 6):
		var tier := int(raw_tier)
		var tier_brain := BotBrain.new(types, tier, 7300 + tier)
		var tier_load_view := _load_view(types)
		var tier_load_action: Dictionary = tier_brain.decide(tier_load_view, 1)
		_check(str(tier_load_action.get("type", "")) == "load_bag" and Harness.check_action_shape(tier_load_action, tier_load_view, 1, types) == "",
			"tier %d load_bag is a legal shape: %s" % [tier, str(tier_load_action)])
		var tier_decl_view := _declaration_view(types)
		var tier_decl_action: Dictionary = tier_brain.decide(tier_decl_view, 1)
		_check(str(tier_decl_action.get("type", "")) == "declare" and Harness.check_action_shape(tier_decl_action, tier_decl_view, 1, types) == "",
			"tier %d declare is a legal shape: %s" % [tier, str(tier_decl_action)])

	print("BOT_BRAIN_TEST unit shapes OK (%d checks so far)" % _checks)


# ---------------------------------------------------------------------------
# 2. Payment unit tests (minimal legal goods selection, dynamic catalog)
# ---------------------------------------------------------------------------


func _paid_value(types: Array, goods: Array) -> int:
	var total := 0
	for t in range(goods.size()):
		total += int(goods[t]) * _type_value(types, t)
	return total


func _run_payment_unit_tests(types: Array) -> void:
	var n := types.size()
	var brain := BotBrain.new(types, BotBrain.HARD, 5005)
	var legal_ids := Harness.legal_type_ids(types)
	var max_legal := 0
	var max_contra := 0
	for t in range(n):
		if legal_ids.has(t):
			max_legal = maxi(max_legal, _type_value(types, t))
		else:
			max_contra = maxi(max_contra, _type_value(types, t))

	# Case A: legal goods cover the debt -> legal only, minimal total value.
	var stand_a := _counts(n, {0: 3, 1: 1, 3: 1, 6: 1})
	var act_a: Dictionary = brain.decide(_pending_view(n, stand_a, 7), 0)
	var goods_a: Array = act_a.get("goods", [])
	_check(str(act_a.get("type", "")) == "pay_debt", "payment A: returns pay_debt")
	_check(Harness.check_payment_legal(types, stand_a, 7, goods_a) == "", "payment A legal: %s" % Harness.check_payment_legal(types, stand_a, 7, goods_a))
	# Several minimal legal subsets sum to 7 (chicken+cheese, or 2 apples+cheese);
	# only the total value, legality and "no contraband" are fixed.
	_check(_paid_value(types, goods_a) == 7 and int(goods_a[6]) == 0, "payment A picks a minimal legal-only subset worth 7: %s" % str(goods_a))

	# Case B: legal value is insufficient -> all legal goods + minimal contraband top-up.
	var stand_b := _counts(n, {0: 2, 4: 1, 5: 1})
	var act_b: Dictionary = brain.decide(_pending_view(n, stand_b, 12), 0)
	var goods_b: Array = act_b.get("goods", [])
	_check(Harness.check_payment_legal(types, stand_b, 12, goods_b) == "", "payment B legal: %s" % Harness.check_payment_legal(types, stand_b, 12, goods_b))
	_check(int(goods_b[0]) == 2, "payment B hands over all 2 legal apples")
	_check(int(goods_b[4]) == 1 and int(goods_b[5]) == 1, "payment B tops up with pepper+mead (13 >= 8 needed): %s" % str(goods_b))

	# Case C: every good is still not enough -> hand over everything.
	var stand_c := _counts(n, {0: 1, 4: 1})
	var act_c: Dictionary = brain.decide(_pending_view(n, stand_c, 50), 0)
	var goods_c: Array = act_c.get("goods", [])
	_check(Harness.check_payment_legal(types, stand_c, 50, goods_c) == "", "payment C legal: %s" % Harness.check_payment_legal(types, stand_c, 50, goods_c))
	_check(int(goods_c[0]) == 1 and int(goods_c[4]) == 1, "payment C hands over all legal + all contraband")

	# Case D: exact boundary of the legal value -> never touch contraband.
	var stand_d := _counts(n, {0: 2, 1: 1, 6: 1})
	var act_d: Dictionary = brain.decide(_pending_view(n, stand_d, 7), 0)
	var goods_d: Array = act_d.get("goods", [])
	_check(Harness.check_payment_legal(types, stand_d, 7, goods_d) == "", "payment D legal")
	_check(int(goods_d[6]) == 0, "payment D exact-boundary debt uses legal goods only")
	_check(_paid_value(types, goods_d) == 7, "payment D pays exactly 7")

	# Royal Goods: expensive contraband must participate in the top-up and be
	# sized against its own catalog value/penalty, not the old 8-type layout.
	if n >= 15:
		var stand_r := _counts(n, {0: 1, 8: 2})  # apple(2) + 2 green apples(4 each, count-as 2 apples)
		var act_r: Dictionary = brain.decide(_pending_view(n, stand_r, 5), 0)
		var goods_r: Array = act_r.get("goods", [])
		_check(Harness.check_payment_legal(types, stand_r, 5, goods_r) == "", "payment Royal legal: %s" % Harness.check_payment_legal(types, stand_r, 5, goods_r))
		_check(int(goods_r[0]) == 1, "payment Royal hands over the legal apple first")
		_check(int(goods_r[8]) == 1 and Harness.counts_sum(goods_r) == 2, "payment Royal tops up with one green apple (value 4 >= 3): %s" % str(goods_r))
		_check(_paid_value(types, goods_r) == 6, "payment Royal total value == 6")

	# Randomised property test: always legal, minimal overshoot, dynamic arrays.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261219
	var random_cases := 160
	for case_index in range(random_cases):
		var stand := _zero(n)
		for t in range(n):
			var cap := 3 if t < 4 else 2
			stand[t] = rng.randi_range(0, cap) if rng.randf() < 0.55 else 0
		var total := _paid_value(types, stand)
		if total <= 0:
			continue
		var remaining := rng.randi_range(1, total + 6)
		var view := _pending_view(n, stand, remaining)
		var action: Dictionary = brain.decide(view, 0)
		if str(action.get("type", "")) != "pay_debt":
			_check(false, "random payment %d: expected pay_debt, got %s" % [case_index, JSON.stringify(action)])
			continue
		var goods: Array = action.get("goods", [])
		var legal_error := Harness.check_payment_legal(types, stand, remaining, goods)
		if not legal_error.is_empty():
			_check(false, "random payment %d (remaining=%d stand=%s goods=%s): %s" % [case_index, remaining, str(stand), str(goods), legal_error])
			continue
		_checks += 1
		var legal_stand_value := 0
		var legal_selected_value := 0
		var legal_selected_count := 0
		var legal_stand_count := 0
		for t in range(n):
			if legal_ids.has(t):
				legal_stand_value += int(stand[t]) * _type_value(types, t)
				legal_selected_value += int(goods[t]) * _type_value(types, t)
				legal_selected_count += int(goods[t])
				legal_stand_count += int(stand[t])
		if legal_stand_value >= remaining:
			# minimal legal subset: overshoot is smaller than one legal card
			_check(legal_selected_value >= remaining and legal_selected_value - remaining < max_legal,
				"random payment %d: legal selection should be minimal, paid %d for debt %d" % [case_index, legal_selected_value, remaining])
		else:
			_check(legal_selected_count == legal_stand_count, "random payment %d: all legal goods must be handed over" % case_index)
			var contraband_selected_value := 0
			var contraband_selected_count := 0
			var contraband_stand_count := 0
			var contraband_stand_value := 0
			for t in range(n):
				if not legal_ids.has(t):
					contraband_selected_value += int(goods[t]) * _type_value(types, t)
					contraband_selected_count += int(goods[t])
					contraband_stand_count += int(stand[t])
					contraband_stand_value += int(stand[t]) * _type_value(types, t)
			var need := remaining - legal_stand_value
			if contraband_stand_value >= need:
				_check(contraband_selected_value >= need and contraband_selected_value - need < max_contra,
					"random payment %d: contraband selection should be minimal, paid %d for need %d" % [case_index, contraband_selected_value, need])
			else:
				_check(contraband_selected_count == contraband_stand_count, "random payment %d: must hand over all contraband when value is still insufficient" % case_index)
		if case_index % 40 == 0:
			_check(brain.decide(view, 1).is_empty(), "random payment %d: non-debtor waits" % case_index)
	print("BOT_BRAIN_TEST unit payments OK (%d checks so far; %d random cases)" % [_checks, random_cases])


# ---------------------------------------------------------------------------
# 3. Self-play suites
# ---------------------------------------------------------------------------


func _merge_counts(target: Dictionary, source: Variant) -> void:
	if not (source is Dictionary):
		return
	for raw_key in (source as Dictionary).keys():
		target[raw_key] = int(target.get(raw_key, 0)) + int((source as Dictionary).get(raw_key, 0))


func _format_counts(counts: Dictionary) -> String:
	var keys: Array = counts.keys()
	keys.sort_custom(func(a, b) -> bool: return str(a) < str(b))
	var parts: PackedStringArray = PackedStringArray()
	for key in keys:
		parts.append("%s:%d" % [str(key), int(counts.get(key, 0))])
	return "{" + ", ".join(parts) + "}"


func _brain_seeds(seed_value: int, player_count: int) -> Array:
	var seeds: Array = []
	for seat in range(player_count):
		seeds.append(seed_value * 101 + seat * 7919 + 17)
	return seeds


func _top_total(result: Dictionary) -> int:
	var scoreboard: Variant = result.get("scoreboard", [])
	if scoreboard is Array:
		for row in (scoreboard as Array):
			if row is Dictionary and int((row as Dictionary).get("rank", 0)) == 1:
				return int((row as Dictionary).get("total", 0))
	return 0


func _check_game_result(result: Dictionary, context: String, suite_name: String, agg: Dictionary) -> void:
	var ok := bool(result.get("ok", false))
	_check(ok, "%s: game failed: %s" % [context, str(result.get("error", "unknown"))])
	if not ok:
		return
	# Options reflect the requested variant whenever the core exposes them.
	var options_raw: Variant = result.get("options")
	if options_raw is Dictionary:
		var options: Dictionary = options_raw
		if suite_name == "royal":
			_check(bool(options.get("use_royal_goods", false)) == true, "%s: options.use_royal_goods should be true" % context)
			_check(int(options.get("hand_size", 6)) == 7, "%s: options.hand_size should be 7" % context)
			_check(int(options.get("remove_random", 0)) == 10, "%s: options.remove_random should be 10" % context)
		else:
			_check(bool(options.get("use_royal_goods", false)) == false, "%s: base game should not enable royal goods" % context)
			_check(int(options.get("hand_size", 6)) == 6, "%s: base hand_size should be 6" % context)
			_check(int(options.get("remove_random", 0)) == 0, "%s: base remove_random should be 0" % context)
	var stats: Dictionary = result.get("stats", {})
	_merge_counts(agg["actions"], stats.get("actions", {}))
	_merge_counts(agg["phases"], stats.get("phases", {}))
	_merge_counts(agg["bags"], stats.get("bags_by_size", {}))
	merge_suite(agg, stats)
	agg["games"] = int(agg.get("games", 0)) + 1
	agg["steps"] = int(agg.get("steps", 0)) + int(result.get("steps", 0))
	agg["top_total"] = int(agg.get("top_total", 0)) + _top_total(result)
	agg["royal_final"] = int(agg.get("royal_final", 0)) + int(result.get("royal_in_final_stands", 0))
	agg["royal_inspected"] = int(agg.get("royal_inspected", 0)) + int(stats.get("royal_cards_inspected", 0))


func merge_suite(agg: Dictionary, stats: Dictionary) -> void:
	agg["truthful_inspections"] = int(agg.get("truthful_inspections", 0)) + int(stats.get("truthful_inspections", 0))
	agg["lies_found"] = int(agg.get("lies_found", 0)) + int(stats.get("lies_found", 0))
	agg["bribed_passes"] = int(agg.get("bribed_passes", 0)) + int(stats.get("bribed_passes", 0))
	agg["free_passes"] = int(agg.get("free_passes", 0)) + int(stats.get("free_passes", 0))
	agg["offers"] = int(agg.get("offers", 0)) + int(stats.get("offers", 0))
	agg["nonzero_offers"] = int(agg.get("nonzero_offers", 0)) + int(stats.get("nonzero_offers", 0))
	agg["fines"] = int(agg.get("fines", 0)) + int(stats.get("fines", 0))
	agg["compensation"] = int(agg.get("compensation", 0)) + int(stats.get("compensation", 0))
	agg["debts_paid"] = int(agg.get("debts_paid", 0)) + int(stats.get("debts_paid", 0))
	agg["declared_truthful"] = int(agg.get("declared_truthful", 0)) + int(stats.get("declared_truthful", 0))
	agg["declared_lies"] = int(agg.get("declared_lies", 0)) + int(stats.get("declared_lies", 0))
	agg["gold_offered"] = int(agg.get("gold_offered", 0)) + int(stats.get("gold_offered", 0))
	agg["stand_goods_offered"] = int(agg.get("stand_goods_offered", 0)) + int(stats.get("stand_goods_offered", 0))
	agg["bag_goods_promised"] = int(agg.get("bag_goods_promised", 0)) + int(stats.get("bag_goods_promised", 0))


## Behaviour entry for one difficulty tier (homogeneous tables only).
func _accumulate_behaviour(by_difficulty: Dictionary, difficulty: int, result: Dictionary) -> void:
	var entry: Dictionary = by_difficulty.get(difficulty, {"games": 0, "steps": 0, "top_total": 0, "bags": {}})
	entry["games"] = int(entry.get("games", 0)) + 1
	entry["steps"] = int(entry.get("steps", 0)) + int(result.get("steps", 0))
	entry["top_total"] = int(entry.get("top_total", 0)) + _top_total(result)
	_merge_counts(entry["bags"], result.get("stats", {}).get("bags_by_size", {}))
	merge_suite(entry, result.get("stats", {}))
	by_difficulty[difficulty] = entry


func _behaviour_metrics(entry: Dictionary) -> Dictionary:
	var bags: Dictionary = entry.get("bags", {})
	var bags_total := 0
	var bag_size_sum := 0
	for raw_size in bags.keys():
		bags_total += int(bags[raw_size])
		bag_size_sum += int(raw_size) * int(bags[raw_size])
	var inspected := int(entry.get("truthful_inspections", 0)) + int(entry.get("lies_found", 0))
	var declarations := int(entry.get("declared_truthful", 0)) + int(entry.get("declared_lies", 0))
	var games := maxi(1, int(entry.get("games", 0)))
	var nonzero := maxi(1, int(entry.get("nonzero_offers", 0)))
	return {
		"games": int(entry.get("games", 0)),
		"steps": int(entry.get("steps", 0)),
		"bags_total": bags_total,
		"avg_bag": float(bag_size_sum) / float(maxi(1, bags_total)),
		"honest_rate": float(entry.get("declared_truthful", 0)) / float(maxi(1, declarations)),
		"inspect_rate": float(inspected) / float(maxi(1, bags_total)),
		"truth_share": float(entry.get("truthful_inspections", 0)) / float(maxi(1, inspected)),
		"offer_rate": float(entry.get("nonzero_offers", 0)) / float(maxi(1, bags_total)),
		"accepted_rate": float(entry.get("bribed_passes", 0)) / float(maxi(1, bags_total)),
		"avg_gold_per_offer": float(entry.get("gold_offered", 0)) / float(nonzero),
		"avg_gold_per_bag": float(entry.get("gold_offered", 0)) / float(maxi(1, bags_total)),
		"avg_promised": float(entry.get("bag_goods_promised", 0)) / float(nonzero),
		"avg_top": float(entry.get("top_total", 0)) / float(games),
	}


func _run_selfplay_suites(core, types: Array, royal_supported: bool) -> Dictionary:
	var suites: Array = [{"name": "base", "extra": {}, "seed_offset": 0}]
	if royal_supported:
		suites.append({
			"name": "royal",
			"extra": {"use_royal_goods": true, "hand_size": 7, "remove_random": 10},
			"seed_offset": 5000,
		})
	else:
		print("BOT_BRAIN_TEST NOTE: catalog has %d types (<15); Royal Goods suite skipped." % types.size())

	var all_agg := {"games": 0, "steps": 0, "actions": {}, "phases": {}, "bags": {},
		"truthful_inspections": 0, "lies_found": 0, "bribed_passes": 0, "free_passes": 0,
		"offers": 0, "nonzero_offers": 0, "fines": 0, "compensation": 0, "debts_paid": 0,
		"declared_truthful": 0, "declared_lies": 0, "gold_offered": 0,
		"stand_goods_offered": 0, "bag_goods_promised": 0,
		"top_total": 0, "royal_final": 0, "royal_inspected": 0, "by_difficulty": {}}

	for raw_suite in suites:
		var suite: Dictionary = raw_suite
		var suite_name := str(suite["name"])
		var extra: Dictionary = suite["extra"]
		var seed_offset := int(suite["seed_offset"])
		var suite_agg := {"games": 0, "steps": 0, "actions": {}, "phases": {}, "bags": {},
			"truthful_inspections": 0, "lies_found": 0, "bribed_passes": 0, "free_passes": 0,
			"offers": 0, "nonzero_offers": 0, "fines": 0, "compensation": 0, "debts_paid": 0,
			"declared_truthful": 0, "declared_lies": 0, "gold_offered": 0,
			"stand_goods_offered": 0, "bag_goods_promised": 0,
			"top_total": 0, "royal_final": 0, "royal_inspected": 0}
		var suite_started := Time.get_ticks_msec()
		print("BOT_BRAIN_TEST suite=%s config_extra=%s" % [suite_name, str(extra)])

		for raw_count in PLAYER_COUNTS:
			var player_count := int(raw_count)
			for raw_difficulty in DIFFICULTIES:
				var difficulty := int(raw_difficulty)
				var combo_games := 0
				var combo_steps := 0
				var combo_top := 0
				for raw_seed in BASE_SEEDS:
					var seed_value := seed_offset + int(raw_seed) + player_count * 100 + difficulty * 10
					var seat_difficulties: Array = []
					for _i in range(player_count):
						seat_difficulties.append(difficulty)
					var result: Dictionary = Harness.play_game(
						core, types, player_count, seat_difficulties, _brain_seeds(seed_value, player_count),
						extra,
						{"seed": seed_value, "starting_sheriff": seed_value % player_count, "record_trace": false})
					var context := "%s players=%d difficulty=%d seed=%d" % [suite_name, player_count, difficulty, seed_value]
					_check_game_result(result, context, suite_name, suite_agg)
					if bool(result.get("ok", false)):
						_accumulate_behaviour(all_agg["by_difficulty"], difficulty, result)
					_merge_counts(all_agg["actions"], result.get("stats", {}).get("actions", {}))
					_merge_counts(all_agg["phases"], result.get("stats", {}).get("phases", {}))
					_merge_counts(all_agg["bags"], result.get("stats", {}).get("bags_by_size", {}))
					merge_suite(all_agg, result.get("stats", {}))
					all_agg["games"] = int(all_agg["games"]) + 1
					all_agg["steps"] = int(all_agg["steps"]) + int(result.get("steps", 0))
					all_agg["top_total"] = int(all_agg["top_total"]) + _top_total(result)
					all_agg["royal_final"] = int(all_agg["royal_final"]) + int(result.get("royal_in_final_stands", 0))
					all_agg["royal_inspected"] = int(all_agg["royal_inspected"]) + int(result.get("stats", {}).get("royal_cards_inspected", 0))
					combo_games += 1
					combo_steps += int(result.get("steps", 0))
					combo_top += _top_total(result)
				var diff_label: String = str(DIFFICULTY_LABELS[difficulty]) if difficulty >= 0 and difficulty < DIFFICULTY_LABELS.size() else str(difficulty)
				print("SELFPLAY %-5s %dp %-7s games=%d steps=%d avg_steps=%.1f avg_top=%.1f" % [
					suite_name, player_count, diff_label, combo_games, combo_steps,
					float(combo_steps) / maxf(1.0, float(combo_games)),
					float(combo_top) / maxf(1.0, float(combo_games))])

		# Mixed-difficulty tables: easy/normal/hard merchants sharing one game.
		for raw_count in PLAYER_COUNTS:
			var player_count := int(raw_count)
			var seats: Array = MIXED_SEATS.get(player_count, [])
			var seed_value := seed_offset + 9000 + player_count * 100
			var result: Dictionary = Harness.play_game(
				core, types, player_count, seats, _brain_seeds(seed_value, player_count), extra,
				{"seed": seed_value, "starting_sheriff": seed_value % player_count, "record_trace": false})
			var context := "%s mixed seats=%s seed=%d" % [suite_name, str(seats), seed_value]
			_check_game_result(result, context, suite_name, suite_agg)
			_merge_counts(all_agg["actions"], result.get("stats", {}).get("actions", {}))
			_merge_counts(all_agg["phases"], result.get("stats", {}).get("phases", {}))
			_merge_counts(all_agg["bags"], result.get("stats", {}).get("bags_by_size", {}))
			merge_suite(all_agg, result.get("stats", {}))
			all_agg["games"] = int(all_agg["games"]) + 1
			all_agg["steps"] = int(all_agg["steps"]) + int(result.get("steps", 0))
			all_agg["top_total"] = int(all_agg["top_total"]) + _top_total(result)
			all_agg["royal_final"] = int(all_agg["royal_final"]) + int(result.get("royal_in_final_stands", 0))
			all_agg["royal_inspected"] = int(all_agg["royal_inspected"]) + int(result.get("stats", {}).get("royal_cards_inspected", 0))
			print("SELFPLAY %-5s %dp mixed  seats=%s games=1 steps=%d top_total=%d" % [
				suite_name, player_count, str(seats), int(result.get("steps", 0)), _top_total(result)])

		var suite_elapsed := Time.get_ticks_msec() - suite_started
		print("SELFPLAY %-5s TOTAL games=%d steps=%d avg_steps=%.1f elapsed_ms=%d" % [
			suite_name, int(suite_agg["games"]), int(suite_agg["steps"]),
			float(suite_agg["steps"]) / maxf(1.0, float(suite_agg["games"])), suite_elapsed])
		print("SELFPLAY %-5s ACTIONS %s" % [suite_name, _format_counts(suite_agg["actions"])])
		print("SELFPLAY %-5s PHASES %s" % [suite_name, _format_counts(suite_agg["phases"])])
		print("SELFPLAY %-5s BAGS %s" % [suite_name, _format_counts(suite_agg["bags"])])
		print("SELFPLAY %-5s OUTCOMES truthful_inspections=%d lies_found=%d bribed_passes=%d free_passes=%d offers=%d nonzero_offers=%d fines=%d compensation=%d debts_paid=%d" % [
			suite_name, int(suite_agg["truthful_inspections"]), int(suite_agg["lies_found"]),
			int(suite_agg["bribed_passes"]), int(suite_agg["free_passes"]), int(suite_agg["offers"]),
			int(suite_agg["nonzero_offers"]), int(suite_agg["fines"]), int(suite_agg["compensation"]),
			int(suite_agg["debts_paid"])])
		if suite_name == "royal":
			_check(int(suite_agg["royal_final"]) > 0, "Royal suite must place Royal Goods cards on final stands (got %d)" % int(suite_agg["royal_final"]))
			print("SELFPLAY royal  ROYAL_CARDS final_stands=%d inspected=%d" % [int(suite_agg["royal_final"]), int(suite_agg["royal_inspected"])])
		else:
			_check(int(suite_agg["royal_final"]) == 0, "base suite must not contain Royal Goods cards (got %d)" % int(suite_agg["royal_final"]))

	# Per-tier behaviour table (homogeneous tables only, base + royal combined).
	var by_difficulty: Dictionary = all_agg["by_difficulty"]
	if not by_difficulty.is_empty():
		print("BOT_BRAIN_TEST BEHAVIOUR_BY_DIFFICULTY (homogeneous tables, base + royal)")
		var tier_keys: Array = by_difficulty.keys()
		tier_keys.sort()
		for raw_tier in tier_keys:
			var tier := int(raw_tier)
			var metrics := _behaviour_metrics(by_difficulty[raw_tier])
			var tier_label: String = str(DIFFICULTY_LABELS[tier]) if tier >= 0 and tier < DIFFICULTY_LABELS.size() else str(tier)
			var tier_zh: String = str(BotBrain.DIFFICULTY_NAMES[tier]) if tier >= 0 and tier < BotBrain.DIFFICULTY_NAMES.size() else "?"
			print("BEHAVIOUR tier=%d(%s/%s) games=%d avg_steps=%.1f avg_bag=%.2f honest_rate=%.2f inspect_rate=%.2f truth_share=%.2f offer_rate=%.2f accepted_rate=%.2f gold_per_offer=%.1f gold_per_bag=%.1f promised_per_offer=%.1f avg_top=%.1f" % [
				tier, tier_label, tier_zh, int(metrics["games"]),
				float(metrics["steps"]) / float(maxi(1, int(metrics["games"]))),
				float(metrics["avg_bag"]), float(metrics["honest_rate"]), float(metrics["inspect_rate"]),
				float(metrics["truth_share"]), float(metrics["offer_rate"]), float(metrics["accepted_rate"]),
				float(metrics["avg_gold_per_offer"]), float(metrics["avg_gold_per_bag"]),
				float(metrics["avg_promised"]), float(metrics["avg_top"])])
		if by_difficulty.has(0) and by_difficulty.has(4) and by_difficulty.has(5):
			var easy_m := _behaviour_metrics(by_difficulty[0])
			var gambler_m := _behaviour_metrics(by_difficulty[4])
			var good_m := _behaviour_metrics(by_difficulty[5])
			_check(float(good_m["honest_rate"]) >= 0.80,
				"good guy (tier 5) should declare truthfully >= 80%% of the time (got %.2f)" % float(good_m["honest_rate"]))
			_check(float(good_m["honest_rate"]) > float(gambler_m["honest_rate"]) + 0.15,
				"good guy must be clearly more honest than gambler (good=%.2f gambler=%.2f)" % [float(good_m["honest_rate"]), float(gambler_m["honest_rate"])])
			_check(float(gambler_m["avg_bag"]) > float(good_m["avg_bag"]) + 1.0,
				"gambler should load clearly bigger bags than good guy (gambler=%.2f good=%.2f)" % [float(gambler_m["avg_bag"]), float(good_m["avg_bag"])])
			_check(float(gambler_m["offer_rate"]) > float(good_m["offer_rate"]) + 0.2,
				"gambler should make real offers far more often than good guy (gambler=%.2f good=%.2f)" % [float(gambler_m["offer_rate"]), float(good_m["offer_rate"])])
			_check(float(gambler_m["inspect_rate"]) > float(good_m["inspect_rate"]) + 0.1,
				"gambler Sheriff should inspect speculatively more than good guy (gambler=%.2f good=%.2f)" % [float(gambler_m["inspect_rate"]), float(good_m["inspect_rate"])])
			_check(float(gambler_m["avg_gold_per_bag"]) > float(good_m["avg_gold_per_bag"]) + 1.0,
				"gambler should offer more gold per bag than good guy (gambler=%.1f good=%.1f)" % [float(gambler_m["avg_gold_per_bag"]), float(good_m["avg_gold_per_bag"])])
			_check(float(easy_m["honest_rate"]) > float(gambler_m["honest_rate"]),
				"easy should still be more honest than gambler (easy=%.2f gambler=%.2f)" % [float(easy_m["honest_rate"]), float(gambler_m["honest_rate"])])
		print("BOT_BRAIN_TEST behaviour table done")

	# Coverage assertions across the whole run.
	var required_actions: Array = ["market", "load_bag", "declare", "select_target", "offer",
		"accept_offer", "inspect", "pass", "cancel_target", "pay_debt", "end_round"]
	for raw_action in required_actions:
		var action_name := str(raw_action)
		_check(int(all_agg["actions"].get(action_name, 0)) > 0,
			"self-play must exercise action '%s' (all actions=%s)" % [action_name, _format_counts(all_agg["actions"])])
	for raw_phase in ["market", "load", "declaration", "inspection", "round_end"]:
		var phase_name := str(raw_phase)
		_check(int(all_agg["phases"].get(phase_name, 0)) > 0,
			"self-play must exercise phase '%s' (all phases=%s)" % [phase_name, _format_counts(all_agg["phases"])])
	for bag_size in range(1, 6):
		_check(int(all_agg["bags"].get(bag_size, 0)) > 0,
			"self-play must use bags of size %d (bags=%s)" % [bag_size, _format_counts(all_agg["bags"])])
	# Behaviour sanity (not exact balance): both sides of the negotiation happen.
	_check(int(all_agg["truthful_inspections"]) > 0 and int(all_agg["lies_found"]) > 0,
		"both truthful and lying bags should be inspected at least once")
	_check(int(all_agg["bribed_passes"]) > 0 and int(all_agg["free_passes"]) > 0,
		"both accepted bribes and free passes should happen")
	_check(int(all_agg["nonzero_offers"]) > 0, "some meaningful offers should be submitted")
	var bags_total := 0
	for raw_size in all_agg["bags"].keys():
		bags_total += int(all_agg["bags"][raw_size])
	var declared_total := int(all_agg.get("declared_truthful", 0)) + int(all_agg.get("declared_lies", 0))
	_check(declared_total == bags_total, "declared bags (%d) should equal total resolved bags (%d)" % [declared_total, bags_total])
	_check(int(all_agg.get("declared_truthful", 0)) > 0 and int(all_agg.get("declared_lies", 0)) > 0,
		"both truthful and lying declarations should occur")

	print("BOT_BRAIN_TEST self-play aggregate: games=%d steps=%d actions=%s" % [
		int(all_agg["games"]), int(all_agg["steps"]), _format_counts(all_agg["actions"])])
	print("BOT_BRAIN_TEST self-play outcomes: %s" % _format_counts({
		"truthful_inspections": all_agg["truthful_inspections"], "lies_found": all_agg["lies_found"],
		"bribed_passes": all_agg["bribed_passes"], "free_passes": all_agg["free_passes"],
		"offers": all_agg["offers"], "nonzero_offers": all_agg["nonzero_offers"],
		"fines": all_agg["fines"], "compensation": all_agg["compensation"], "debts_paid": all_agg["debts_paid"],
		"declared_truthful": all_agg["declared_truthful"], "declared_lies": all_agg["declared_lies"],
		"gold_offered": all_agg["gold_offered"], "bag_goods_promised": all_agg["bag_goods_promised"],
	}))
	return all_agg


# ---------------------------------------------------------------------------
# 4. Determinism / seed reproducibility
# ---------------------------------------------------------------------------


func _run_determinism_test(core, types: Array) -> void:
	# Mixed new tiers (master, gambler, good guy, normal) so their RNG paths are
	# covered by the same-seed replay check too.
	var seats: Array = [3, 4, 5, 1]
	var brain_seeds: Array = [111, 222, 333, 444]
	var extra := {}
	var first: Dictionary = Harness.play_game(core, types, 4, seats, brain_seeds, extra,
		{"seed": 9001, "starting_sheriff": 0, "record_trace": true})
	var second: Dictionary = Harness.play_game(core, types, 4, seats, brain_seeds, extra,
		{"seed": 9001, "starting_sheriff": 0, "record_trace": true})
	var third: Dictionary = Harness.play_game(core, types, 4, seats, brain_seeds, extra,
		{"seed": 9002, "starting_sheriff": 0, "record_trace": true})
	_check(bool(first.get("ok", false)) and bool(second.get("ok", false)) and bool(third.get("ok", false)),
		"determinism games must complete")
	if not bool(first.get("ok", false)) or not bool(second.get("ok", false)):
		print("BOT_BRAIN_TEST determinism skipped due to failed game: ", first.get("error", ""), " / ", second.get("error", ""))
		return
	_check(int(first.get("steps", -1)) == int(second.get("steps", -2)), "same-seed replay must take the same number of steps")
	_check(str(first.get("trace_hash", "")) != "", "trace hash must be recorded")
	_check(str(first.get("trace_hash", "x")) == str(second.get("trace_hash", "y")), "same-seed replay must produce an identical action trace")
	_check(JSON.stringify(first.get("scoreboard", [])) == JSON.stringify(second.get("scoreboard", [])), "same-seed replay must produce an identical final scoreboard")
	_check(str(first.get("trace_hash", "")) != str(third.get("trace_hash", "")), "different seeds should produce a different action trace")
	print("BOT_BRAIN_TEST determinism OK steps=%d trace_hash=%s" % [int(first.get("steps", 0)), str(first.get("trace_hash", ""))])
