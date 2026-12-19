extends RefCounted
## BotBrain — pure, view-driven AI decision module for "Sheriff of Nottingham".
##
## Public API
## ----------
##   const BotBrain = preload("res://scripts/bot_brain.gd")
##   var brain := BotBrain.new(catalog["types"], difficulty, seed_value)
##   var action: Dictionary = brain.decide(view_for_me, my_seat_index)
##
##   difficulty: 0 = 简单 (easy), 1 = 普通 (normal), 2 = 困难 (hard),
##               3 = 大师 (master), 4 = 赌徒 (gambler), 5 = 老好人 (good guy).
##               Values outside 0..5 are clamped.  The 0..2 behaviour is kept
##               compatible with v1.1; see DIFFICULTY_NAMES for UI labels.
##   card_defs : the `types` array from NDHEngine.get_catalog() (8 base types,
##               or 15 once Royal Goods are enabled).  Type count, legal flag,
##               value, penalty and count_as* fields are all read dynamically;
##               every counts array the brain emits has size card_defs.size().
##   seed_value: integer RNG seed.  Same seed + same view sequence = same
##               decisions (the brain is deterministic and UI/Net independent).
##
## The brain only reads the filtered view it is handed:
##   * private data is read exclusively from `players[my_index]`
##     (hand / bag / stand / gold / declaration / bag_locked ...);
##   * other seats are observed only through public fields (gold, declaration,
##     legal, legal_count, contraband_count, resolved, passed, inspected,
##     is_sheriff) and the public `log` (declared / target_selected /
##     bag_inspected / bag_passed ...).
## It never reads another seat's hand, bag, stand or contraband arrays.
##
## Actions returned (all legal for the current engine state)
## ----------------------------------------------------------
##   market       {"type":"market","set_aside":counts,"take_pile_0":int,
##                 "take_pile_1":int,"discard_pile":int}
##   load_bag     {"type":"load_bag","cards":counts}                    (1..5 cards)
##   declare      {"type":"declare","goods":legal_type_index,"count":int}
##   select_target{"type":"select_target","target":int}
##   offer        {"type":"offer","gold":int,"stand_goods":counts,"bag_goods":counts}
##   accept_offer {"type":"accept_offer"}
##   inspect      {"type":"inspect","discard_pile":0|1}
##   pass         {"type":"pass"}
##   cancel_target{"type":"cancel_target"}
##   pay_debt     {"type":"pay_debt","goods":counts}
##   end_round    {"type":"end_round"}
##   {}           means "not my decision right now" / "wait".
##
## Difficulty personalities
## ------------------------
##   easy   (0): small 1-3 card bags, mostly truthful with occasional naive
##               smuggling; rarely bribes; easy Sheriff accepts almost any
##               offer and rarely opens bags (only a suspicious 4-5 card or
##               chicken declaration).
##   normal (1): EV-driven 1-4 card bags (safe declared goods + risk-adjusted
##               contraband); offers gold first, then a declared-goods bag
##               promise / cheapest stand goods; Sheriff weighs the offer
##               against its inspection EV and uses caught-lie history lightly.
##   hard   (2): EV-driven 1-5 card bags, more aggressive smuggling of strong
##               contraband, smarter declarations; Sheriff learns each seat's
##               lie rate from the public inspection log, reacts strongly to
##               real offers and picks the highest-EV unresolved bag first.
##   master (3): like hard, but the merchant blends the Sheriff's observed
##               inspection history into bag EV and pays just above the
##               Sheriff's estimated inspect EV (history-aware, no overpaying);
##               the Sheriff uses the public history harder (faster belief
##               updates), discounts promises from caught liars and inspects
##               high-declaration bags on marginal EV.
##   gambler(4): high risk / high reward: loads 3-5 cards, hoards high-value
##               contraband, overbids (gold first, generous bag promises and
##               stand goods, often a full-count bluff), rarely reserves gold;
##               as Sheriff opens bags on hunches (speculative inspections)
##               and accepts large offers readily.
##   good guy(5): mostly honest: picks the most plentiful legal good, loads
##               up to 4 copies of it, correct declaration, only ~10-15%
##               small white lies; rarely and modestly bribes; as Sheriff is
##               trusting: rarely inspects and accepts reasonable offers.
##   All tiers: at most 5 market discards, 1-5 bag cards, declaration count is
##   always the real bag size, and every count array follows card_defs.size().
##
## Calling cadence (host side)
## ---------------------------
##  * Fetch a fresh filtered view (`get_view(seat)` parsed) for the same seat
##    as my_index and call decide(view, seat).  A view whose `you` differs from
##    my_index is rejected with {} so a seat can never accidentally use
##    somebody else's private view.
##  * After every applied action, scan the AI seats again (any order) until no
##    seat returns an action.  With all seats driven by BotBrain exactly one
##    non-empty action exists for every non-game-over state.
##  * `pending` has priority: only the debtor returns pay_debt; all other seats
##    return {} until it is cleared.
##  * Inspection: the sheriff first returns select_target while target == -1.
##    With a selected target but no active offer, the sheriff returns {} ONCE
##    (one poll cycle) so the target can submit its offer; the target's
##    decision returns an {"type":"offer"} action (an all-zero offer simply
##    means "no bribe" and leaves view.inspection.offer empty).  If the sheriff
##    is polled again and there is still no offer it resolves the bag
##    (pass/inspect), or returns cancel_target once when other unanswered bags
##    remain.  So a host that only polls the sheriff still finishes the round,
##    and an AI target always gets its chance to offer when all seats are
##    polled.  With net.gd's ticker: after an AI sheriff selects a human
##    target, `_initial_ai_delay_for_view` already waits bot_sheriff_offer_grace_ms
##    (8 s) before the next tick; that tick is the sheriff's grace {}, and the
##    following 700 ms tick resolves (or cancels) the silent target.  An AI
##    target is polled in the same tick, so its offer arrives without the wait.
##  * A target offers at most once per negotiation state; it never repeats the
##    same offer while the sheriff has not answered.  After cancel_target and
##    re-selection the state differs and it may offer again.
##  * `market` / `load_bag` / `declare` only act for the current actor; the
##    other seats return {}.  `round_end` and `end_round` are handled by the
##    sheriff.  game_over always returns {}.

const EASY := 0
const NORMAL := 1
const HARD := 2
const MASTER := 3
const GAMBLER := 4
const GOOD_GUY := 5
const MAX_DIFFICULTY := GOOD_GUY
const DIFFICULTY_NAMES := ["简单", "普通", "困难", "大师", "赌徒", "老好人"]
const MAX_BAG := 5
const MAX_MARKET_DISCARD := 5

# Base inspection probability used by a merchant's own risk model (per tier).
const INSPECT_BASE := [0.24, 0.34, 0.42, 0.42, 0.24, 0.34]

var card_defs: Array = []
var difficulty: int = NORMAL
var n_types: int = 0

# Card metadata (indexed by card type, all read from card_defs).
var type_id: Array = []
var type_legal: Array = []
var type_value: Array = []
var type_penalty: Array = []
var type_count_3p: Array = []
var type_count_4p: Array = []
var type_king_bonus: Array = []
var type_queen_bonus: Array = []
var type_royal: Array = []
var type_count_as_type: Array = []
var type_count_as_count: Array = []
var legal_ids: Array = []

var rng := RandomNumberGenerator.new()

# Per-brain bookkeeping.  All of it is derived from the views this seat saw.
var _plan_round: int = -1
var _plan_bag_sig: String = ""
var _plan_goods: int = -1
var _last_offer_key: String = ""
var _sheriff_wait_key: String = ""
var _sheriff_wait_count: int = 0
var _cancelled_keys: Dictionary = {}

# Cached public-history parse (log is identical for every viewer).
var _history_log_size: int = -1
var _history_player_stats: Dictionary = {}
var _history_sheriff_stats: Dictionary = {}


func _init(p_card_defs: Array, p_difficulty: int = NORMAL, p_seed_value: int = 0) -> void:
	var defs: Variant = p_card_defs
	# Be forgiving if a caller passes the whole catalog dictionary instead of
	# catalog["types"]; the contract is the array.
	if defs is Dictionary:
		defs = (defs as Dictionary).get("types", [])
	if defs is Array:
		card_defs = defs
	else:
		card_defs = []
	difficulty = clampi(p_difficulty, EASY, MAX_DIFFICULTY)
	rng.seed = int(p_seed_value)
	_read_card_defs()


func _read_card_defs() -> void:
	n_types = card_defs.size()
	type_id.clear()
	type_legal.clear()
	type_value.clear()
	type_penalty.clear()
	type_count_3p.clear()
	type_count_4p.clear()
	type_king_bonus.clear()
	type_queen_bonus.clear()
	type_royal.clear()
	type_count_as_type.clear()
	type_count_as_count.clear()
	legal_ids.clear()
	for index in range(n_types):
		var raw: Variant = card_defs[index]
		var def: Dictionary = raw if raw is Dictionary else {}
		type_id.append(str(def.get("id", "type_%d" % index)))
		var is_legal := bool(def.get("legal", index < 4))
		type_legal.append(is_legal)
		type_value.append(int(def.get("value", 0)))
		type_penalty.append(int(def.get("penalty", 2 if is_legal else 4)))
		type_count_3p.append(int(def.get("count_3p", 0)))
		type_count_4p.append(int(def.get("count_4p", 0)))
		type_king_bonus.append(int(def.get("king_bonus", 0)))
		type_queen_bonus.append(int(def.get("queen_bonus", 0)))
		type_royal.append(bool(def.get("royal", false)))
		# Royal Goods catalog shape (task-3): count_as_type (-1 = none) +
		# count_as_count.  Also tolerate a single `count_as` dictionary/int so
		# the module keeps working if an older draft of the catalog is used.
		var cas_type := int(def.get("count_as_type", -1))
		var cas_count := int(def.get("count_as_count", 0))
		if def.has("count_as") and cas_type < 0:
			var ca: Variant = def.get("count_as")
			if ca is Dictionary:
				cas_type = int((ca as Dictionary).get("type", -1))
				if cas_count <= 0:
					cas_count = int((ca as Dictionary).get("count", 0))
			elif (ca is int or ca is float) and int(ca) >= 0:
				cas_type = int(ca)
				if cas_count <= 0:
					cas_count = 1
		type_count_as_type.append(cas_type)
		type_count_as_count.append(cas_count)
		if is_legal:
			legal_ids.append(index)


# ---------------------------------------------------------------------------
# Public entry point
# ---------------------------------------------------------------------------


func decide(view: Dictionary, my_index: int) -> Dictionary:
	if view.is_empty():
		return {}
	var phase := str(view.get("phase", ""))
	if phase.is_empty() or phase == "game_over":
		return {}
	var players_raw: Variant = view.get("players", [])
	if not (players_raw is Array):
		return {}
	var players: Array = players_raw
	if my_index < 0 or my_index >= players.size():
		return {}
	if view.get("you") != null and int(view.get("you", my_index)) != my_index:
		return {}
	if not (players[my_index] is Dictionary):
		return {}
	var me: Dictionary = players[my_index]

	# A pending debt blocks every other action in the engine.
	var pending: Variant = view.get("pending")
	if pending is Dictionary and bool((pending as Dictionary).get("active", false)):
		if int((pending as Dictionary).get("debtor", -1)) == my_index:
			return _decide_pay_debt(view, my_index, pending)
		return {}

	match phase:
		"market":
			return _decide_market(view, my_index, me)
		"load":
			return _decide_load(view, my_index, me)
		"declaration":
			return _decide_declaration(view, my_index, me)
		"inspection":
			return _decide_inspection(view, my_index)
		"round_end":
			if my_index == int(view.get("sheriff", -1)):
				return {"type": "end_round"}
			return {}
	return {}


# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------


func _zero_counts() -> Array:
	var out: Array = []
	out.resize(n_types)
	out.fill(0)
	return out


func _counts_from(raw: Variant) -> Array:
	var out := _zero_counts()
	if raw is Array:
		var arr: Array = raw
		var limit := mini(arr.size(), n_types)
		for index in range(limit):
			out[index] = maxi(0, int(arr[index]))
	return out


func _sum_counts(counts: Array) -> int:
	var total := 0
	for value in counts:
		total += int(value)
	return total


func _counts_sig(counts: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for value in counts:
		parts.append(str(int(value)))
	return ",".join(parts)


func _player(view: Dictionary, index: int) -> Dictionary:
	var players_raw: Variant = view.get("players", [])
	if not (players_raw is Array):
		return {}
	var players: Array = players_raw
	if index < 0 or index >= players.size():
		return {}
	var raw: Variant = players[index]
	return raw if raw is Dictionary else {}


func _log_size(view: Dictionary) -> int:
	var log_raw: Variant = view.get("log", [])
	if log_raw is Array:
		return (log_raw as Array).size()
	return 0


## How many base legal goods a card counts as for King/Queen scoring.
## Legal cards default to 1; Royal Goods come from the catalog's count_as_*.
func _count_as_amount(t: int) -> int:
	if t < 0 or t >= n_types:
		return 0
	var count := int(type_count_as_count[t])
	if count > 0:
		return count
	return 1 if bool(type_legal[t]) else 0


## Score value with a small allowance for King/Queen potential.  Payment and
## offer accounting use raw `type_value`; this helper is only used by heuristic
## evaluations so count_as from the catalog actually influences decisions.
func _effective_value(t: int) -> float:
	if t < 0 or t >= n_types:
		return 0.0
	return float(type_value[t]) + 0.35 * float(_count_as_amount(t))


func _avg_contraband_penalty() -> float:
	var total := 0.0
	var count := 0
	for t in range(n_types):
		if not bool(type_legal[t]):
			total += float(type_penalty[t])
			count += 1
	if count <= 0:
		return 4.0
	return total / float(count)


func _default_legal_type() -> int:
	var best := -1
	for raw in legal_ids:
		var t := int(raw)
		if best < 0 or int(type_value[t]) < int(type_value[best]):
			best = t
	return best


func _compare_by_keep_asc(a: int, b: int) -> bool:
	var va := _effective_value(a)
	var vb := _effective_value(b)
	if absf(va - vb) > 0.0001:
		return va < vb
	return a < b


func _compare_type_by_value_asc(a: int, b: int) -> bool:
	if int(type_value[a]) != int(type_value[b]):
		return int(type_value[a]) < int(type_value[b])
	return a < b


func _compare_entries_desc(a: Array, b: Array) -> bool:
	var ua := float(a[0])
	var ub := float(b[0])
	if absf(ua - ub) > 0.0001:
		return ua > ub
	return int(a[1]) < int(b[1])


# ---------------------------------------------------------------------------
# Public history (public log only; never private state)
# ---------------------------------------------------------------------------


func _ensure_history(view: Dictionary) -> void:
	var size := _log_size(view)
	if _history_log_size == size:
		return
	_history_player_stats.clear()
	_history_sheriff_stats.clear()
	var log_raw: Variant = view.get("log", [])
	if not (log_raw is Array):
		_history_log_size = size
		return
	var current_sheriff := -1
	for raw in (log_raw as Array):
		if not (raw is Dictionary):
			continue
		var event: Dictionary = raw
		match str(event.get("event", "")):
			"target_selected":
				current_sheriff = int(event.get("sheriff", -1))
			"bag_inspected":
				var inspected := int(event.get("player", -1))
				var pstats: Dictionary = _history_player_stats.get(inspected, {"lies": 0, "truths": 0})
				if bool(event.get("truthful", false)):
					pstats["truths"] = int(pstats.get("truths", 0)) + 1
				else:
					pstats["lies"] = int(pstats.get("lies", 0)) + 1
				_history_player_stats[inspected] = pstats
				if current_sheriff >= 0:
					var sstats: Dictionary = _history_sheriff_stats.get(current_sheriff, {"inspections": 0, "accepted": 0, "free_passes": 0})
					sstats["inspections"] = int(sstats.get("inspections", 0)) + 1
					_history_sheriff_stats[current_sheriff] = sstats
				current_sheriff = -1
			"bag_passed":
				if current_sheriff >= 0:
					var sstats2: Dictionary = _history_sheriff_stats.get(current_sheriff, {"inspections": 0, "accepted": 0, "free_passes": 0})
					if bool(event.get("bribed", false)):
						sstats2["accepted"] = int(sstats2.get("accepted", 0)) + 1
					else:
						sstats2["free_passes"] = int(sstats2.get("free_passes", 0)) + 1
					_history_sheriff_stats[current_sheriff] = sstats2
				current_sheriff = -1
	_history_log_size = size


func _player_history(player_index: int) -> Dictionary:
	var raw: Variant = _history_player_stats.get(player_index, null)
	return raw if raw is Dictionary else {"lies": 0, "truths": 0}


func _sheriff_history(sheriff_index: int) -> Dictionary:
	var raw: Variant = _history_sheriff_stats.get(sheriff_index, null)
	return raw if raw is Dictionary else {"inspections": 0, "accepted": 0, "free_passes": 0}


# ---------------------------------------------------------------------------
# Market phase
# ---------------------------------------------------------------------------


func _decide_market(view: Dictionary, my_index: int, me: Dictionary) -> Dictionary:
	var market: Dictionary = view.get("market", {}) if view.get("market") is Dictionary else {}
	if int(market.get("current", -1)) != my_index:
		return {}
	var action := {
		"type": "market",
		"set_aside": _zero_counts(),
		"take_pile_0": 0,
		"take_pile_1": 0,
		"discard_pile": 0,
	}
	if difficulty == EASY:
		return action
	var hand := _counts_from(me.get("hand"))
	var hand_cards: Array = []
	for t in range(n_types):
		for _i in range(int(hand[t])):
			hand_cards.append(t)
	if hand_cards.is_empty():
		return action
	hand_cards.sort_custom(_compare_by_keep_asc)

	var piles_raw: Variant = view.get("discard_piles", [])
	var pile0: Array = []
	var pile1: Array = []
	if piles_raw is Array:
		var piles: Array = piles_raw
		if piles.size() > 0 and piles[0] is Array:
			pile0 = piles[0]
		if piles.size() > 1 and piles[1] is Array:
			pile1 = piles[1]

	var max_take := 3
	var threshold := 2.0
	if difficulty == HARD or difficulty == MASTER:
		max_take = 5
		threshold = 1.2
	elif difficulty == GAMBLER:
		# The gambler churns the market aggressively looking for big cards.
		max_take = 5
		threshold = 0.6
	elif difficulty == GOOD_GUY:
		max_take = 2
		threshold = 2.5
	var best_gain := 0.0
	var best_t0 := 0
	var best_t1 := 0
	var limit0 := mini(max_take, pile0.size())
	for t0 in range(limit0 + 1):
		var limit1 := mini(max_take - t0, pile1.size())
		for t1 in range(limit1 + 1):
			var k := t0 + t1
			if k <= 0 or k > hand_cards.size():
				continue
			var gain := 0.0
			for j in range(t0):
				gain += _effective_value(int(pile0[j]))
			for j in range(t1):
				gain += _effective_value(int(pile1[j]))
			for j in range(k):
				gain -= _effective_value(int(hand_cards[j]))
			if gain > best_gain + 0.0001:
				best_gain = gain
				best_t0 = t0
				best_t1 = t1
	if best_gain >= threshold:
		var set_aside := _zero_counts()
		for j in range(best_t0 + best_t1):
			set_aside[int(hand_cards[j])] += 1
		action["set_aside"] = set_aside
		action["take_pile_0"] = best_t0
		action["take_pile_1"] = best_t1
		action["discard_pile"] = 0
	return action


# ---------------------------------------------------------------------------
# Load phase: choose 1..5 cards and the declaration that will accompany them
# ---------------------------------------------------------------------------


func _decide_load(view: Dictionary, my_index: int, me: Dictionary) -> Dictionary:
	if my_index == int(view.get("sheriff", -1)):
		return {}
	if bool(me.get("bag_locked", false)):
		return {}
	var hand := _counts_from(me.get("hand"))
	if _sum_counts(hand) <= 0:
		return {}
	var plan := _plan_bag(view, my_index, hand)
	var cards: Array = plan.get("cards", [])
	var goods := int(plan.get("goods", -1))
	var total := _sum_counts(cards)
	if total < 1 or total > MAX_BAG:
		# Defensive fallback: one card from the hand.
		cards = _zero_counts()
		for t in range(n_types):
			if int(hand[t]) > 0:
				cards[t] = 1
				break
	if goods < 0 or goods >= n_types or not bool(type_legal[goods]):
		goods = _default_legal_type()
	_plan_round = int(view.get("round", -1))
	_plan_bag_sig = _counts_sig(cards)
	_plan_goods = goods
	return {"type": "load_bag", "cards": cards}


func _plan_bag(view: Dictionary, my_index: int, hand: Array) -> Dictionary:
	match difficulty:
		EASY:
			return _plan_bag_easy(view, my_index, hand)
		NORMAL:
			return _plan_bag_ev(view, my_index, hand, 4)
		MASTER:
			return _plan_bag_master(view, my_index, hand)
		GAMBLER:
			return _plan_bag_gambler(view, my_index, hand)
		GOOD_GUY:
			return _plan_bag_good_guy(view, my_index, hand)
		_:
			return _plan_bag_ev(view, my_index, hand, MAX_BAG)


func _plan_bag_easy(view: Dictionary, my_index: int, hand: Array) -> Dictionary:
	var declared := -1
	var best_count := 0
	for raw in legal_ids:
		var t := int(raw)
		var count := int(hand[t])
		if count <= 0:
			continue
		if count > best_count or (count == best_count and declared >= 0 and int(type_value[t]) > int(type_value[declared])):
			declared = t
			best_count = count
	if declared >= 0:
		var bag := _zero_counts()
		var take := mini(best_count, rng.randi_range(1, 3))
		bag[declared] = take
		var size := take
		# Easy merchants tell the truth most of the time, now and then they
		# naively slip a contraband / off-type card into an otherwise legal bag.
		if rng.randf() < 0.34 and size < 3:
			var contraband := _best_extra_card(hand, bag, true, declared)
			if contraband >= 0:
				bag[contraband] += 1
				size += 1
		if rng.randf() < 0.18 and size < 3:
			var other := _best_extra_card(hand, bag, false, declared)
			if other >= 0:
				bag[other] += 1
				size += 1
		return {"cards": bag, "goods": declared}
	# No legal card at all in hand: load one or two good cards and declare the
	# safest legal type (a pure bluff).
	var bag2 := _zero_counts()
	var want := rng.randi_range(1, 2)
	for _i in range(want):
		var best := -1
		for t in range(n_types):
			if int(hand[t]) - int(bag2[t]) <= 0:
				continue
			if best < 0 or _effective_value(t) > _effective_value(best):
				best = t
		if best < 0:
			break
		bag2[best] += 1
	return {"cards": bag2, "goods": _default_legal_type()}


func _best_extra_card(hand: Array, bag: Array, want_contraband: bool, declared: int) -> int:
	var best := -1
	for t in range(n_types):
		if int(hand[t]) - int(bag[t]) <= 0:
			continue
		if t == declared:
			continue
		if (not bool(type_legal[t])) != want_contraband:
			continue
		if best < 0 or _effective_value(t) > _effective_value(best):
			best = t
	return best


func _plan_bag_ev(view: Dictionary, my_index: int, hand: Array, max_load: int) -> Dictionary:
	var best_cards: Array = []
	var best_goods := -1
	var best_score := -1e18
	for raw in legal_ids:
		var declared := int(raw)
		var candidates: Array = []
		var same_type := mini(int(hand[declared]), max_load)
		if same_type > 0:
			var truthful := _zero_counts()
			truthful[declared] = same_type
			candidates.append(truthful)
		var mixed := _select_marginal_bag(view, hand, declared, max_load)
		if _sum_counts(mixed) > 0:
			var duplicate := false
			for existing in candidates:
				if _counts_sig(existing) == _counts_sig(mixed):
					duplicate = true
					break
			if not duplicate:
				candidates.append(mixed)
		for bag in candidates:
			var ev := _bag_ev(view, declared, bag)
			var score := ev + rng.randf_range(-0.25, 0.25)
			if score > best_score:
				best_score = score
				best_cards = bag
				best_goods = declared
	if best_goods < 0:
		# No legal declaration available (should not happen): load one card.
		var fallback := _zero_counts()
		for t in range(n_types):
			if int(hand[t]) > 0:
				fallback[t] = 1
				break
		return {"cards": fallback, "goods": _default_legal_type()}
	return {"cards": best_cards, "goods": best_goods}


## Master merchant: like the hard EV planner, but the risk estimate blends in
## the Sheriff's observed inspection history (public log only) and the noise
## is smaller.  Also adds the "high roller" candidate only implicitly through
## the marginal EV selection.
func _plan_bag_master(view: Dictionary, my_index: int, hand: Array) -> Dictionary:
	return _plan_bag_tuned(view, my_index, hand, MAX_BAG, 0.35, 0.0, 0, 0.15)


## Gambler merchant: risk-seeking.  Low assumed inspection probability, a
## bonus for risky value, minimum bag size 3 (when the hand allows), plus an
## explicit "high roller" candidate (biggest, most valuable cards, contraband
## preferred).  Loads 3-5 cards most of the time.
func _plan_bag_gambler(view: Dictionary, my_index: int, hand: Array) -> Dictionary:
	return _plan_bag_tuned(view, my_index, hand, MAX_BAG, 0.0, 0.18, 3, 0.35)


## Good guy merchant: mostly honest.  Stack the most plentiful legal good
## (up to 4 copies, correct declaration); only rarely slip in a small white
## lie (one contraband / off-type card).  If there is no legal card at all he
## must bluff with the best single card.
func _plan_bag_good_guy(view: Dictionary, my_index: int, hand: Array) -> Dictionary:
	var declared := -1
	var best_count := 0
	for raw in legal_ids:
		var t := int(raw)
		var count := int(hand[t])
		if count <= 0:
			continue
		if count > best_count or (count == best_count and declared >= 0 and int(type_value[t]) > int(type_value[declared])):
			declared = t
			best_count = count
	if declared >= 0:
		var bag := _zero_counts()
		var take := mini(best_count, 4)
		bag[declared] = take
		var size := take
		# ~10% + ~5% small white lies; everything else is a truthful bag.
		if rng.randf() < 0.10 and size < 5:
			var contraband := _best_extra_card(hand, bag, true, declared)
			if contraband >= 0:
				bag[contraband] += 1
				size += 1
		elif rng.randf() < 0.06 and size < 5:
			var other := _best_extra_card(hand, bag, false, declared)
			if other >= 0:
				bag[other] += 1
				size += 1
		return {"cards": bag, "goods": declared}
	var bag2 := _zero_counts()
	var best := -1
	for t in range(n_types):
		if int(hand[t]) <= 0:
			continue
		if best < 0 or _effective_value(t) > _effective_value(best):
			best = t
	if best >= 0:
		bag2[best] = 1
	return {"cards": bag2, "goods": _default_legal_type()}


## Shared tuned EV planner used by master and gambler.  `p_blend` mixes the
## base risk model with the observed Sheriff inspection rate; `risk_bonus`
## rewards risky card value (gambler); `min_size` filters tiny bags.
func _plan_bag_tuned(view: Dictionary, my_index: int, hand: Array, max_load: int, p_blend: float, risk_bonus: float, min_size: int, noise: float) -> Dictionary:
	var observed := _observed_sheriff_inspect_rate(view)
	var hand_total := _sum_counts(hand)
	var best_cards: Array = []
	var best_goods := -1
	var best_score := -1e18
	for raw in legal_ids:
		var declared := int(raw)
		var p_hint := _inspect_prob(view, declared, mini(max_load, maxi(1, hand_total)))
		if observed >= 0.0 and p_blend > 0.0:
			p_hint = lerpf(p_hint, observed, clampf(p_blend, 0.0, 1.0))
		var candidates: Array = []
		var same_type := mini(int(hand[declared]), max_load)
		if same_type > 0:
			var truthful := _zero_counts()
			truthful[declared] = same_type
			candidates.append(truthful)
		var mixed := _select_marginal_bag(view, hand, declared, max_load, p_hint)
		if _sum_counts(mixed) > 0:
			candidates.append(mixed)
		if min_size > 0:
			var high := _select_high_roller_bag(hand, declared, max_load, min_size)
			if _sum_counts(high) > 0:
				candidates.append(high)
		var seen: Dictionary = {}
		for bag in candidates:
			var sig := _counts_sig(bag)
			if seen.has(sig):
				continue
			seen[sig] = true
			if min_size > 0 and hand_total >= min_size and _sum_counts(bag) < min_size:
				continue
			# Gambler evaluates with his low risk estimate; master keeps the
			# per-bag-count risk model (like hard) and only uses the observed
			# Sheriff rate to rank the candidate bags.
			var ev := _bag_ev(view, declared, bag, p_hint if min_size > 0 else -1.0, risk_bonus)
			var score := ev + rng.randf_range(-noise, noise)
			if score > best_score:
				best_score = score
				best_cards = bag
				best_goods = declared
	if best_goods < 0:
		return _plan_bag_ev(view, my_index, hand, max_load)
	return {"cards": best_cards, "goods": best_goods}


## "High roller" candidate: sort all hand cards by pass-value, with a bonus
## for non-declared (risky) cards, and take the top max_load cards.  Used by
## the gambler to ensure big, contraband-heavy bags are among the candidates.
func _select_high_roller_bag(hand: Array, declared: int, max_load: int, min_size: int) -> Array:
	var entries: Array = []
	for t in range(n_types):
		var copies := int(hand[t])
		for _i in range(copies):
			var score := _effective_value(t)
			if t != declared:
				score += 1.5
			entries.append([score, t])
	if entries.is_empty():
		return _zero_counts()
	entries.sort_custom(_compare_entries_desc)
	var want := mini(max_load, entries.size())
	want = maxi(want, mini(min_size, entries.size()))
	var bag := _zero_counts()
	for index in range(want):
		bag[int(entries[index][1])] += 1
	return bag


## Observed share of the current Sheriff's resolved bags that were inspected.
## Returns -1.0 until there are at least two public decisions to learn from.
func _observed_sheriff_inspect_rate(view: Dictionary) -> float:
	_ensure_history(view)
	var sheriff := int(view.get("sheriff", -1))
	var stats := _sheriff_history(sheriff)
	var decisions := int(stats.get("inspections", 0)) + int(stats.get("accepted", 0)) + int(stats.get("free_passes", 0))
	if decisions < 2:
		return -1.0
	return clampf(float(int(stats.get("inspections", 0)) + 1) / float(decisions + 2), 0.05, 0.9)


## Greedy expected-value selection for a fixed declaration: safe copies of the
## declared legal good are kept first, other cards are added only while their
## risk-adjusted value is positive.
func _select_marginal_bag(view: Dictionary, hand: Array, declared: int, max_load: int, p_override: float = -1.0) -> Array:
	var p := p_override if p_override >= 0.0 else _inspect_prob(view, declared, max_load)
	var entries: Array = []
	for t in range(n_types):
		var count := int(hand[t])
		if count <= 0:
			continue
		var utility := 0.0
		if t == declared:
			utility = _effective_value(t)
		else:
			utility = (1.0 - p) * _effective_value(t) - p * float(type_penalty[t])
		for _i in range(count):
			entries.append([utility, t])
	if entries.is_empty():
		return _zero_counts()
	entries.sort_custom(_compare_entries_desc)
	var bag := _zero_counts()
	var taken := 0
	for entry in entries:
		if taken >= max_load:
			break
		if float(entry[0]) <= 0.0 and taken > 0:
			break
		bag[int(entry[1])] += 1
		taken += 1
		if float(entry[0]) <= 0.0:
			# First (least bad) card was negative; do not pile on more.
			break
	if taken <= 0:
		bag[int(entries[0][1])] += 1
	return bag


func _bag_ev(view: Dictionary, declared: int, bag: Array, p_override: float = -1.0, risk_bonus: float = 0.0) -> float:
	var count := _sum_counts(bag)
	if count <= 0:
		return -1e9
	var p := p_override if p_override >= 0.0 else _inspect_prob(view, declared, count)
	var safe_value := 0.0
	var risky_value := 0.0
	var risky_penalty := 0.0
	var risky_count := 0
	for t in range(n_types):
		var copies := int(bag[t])
		if copies <= 0:
			continue
		if t == declared:
			safe_value += float(copies) * _effective_value(t)
		else:
			risky_value += float(copies) * _effective_value(t)
			risky_penalty += float(copies) * float(type_penalty[t])
			risky_count += copies
	var ev := safe_value + (1.0 - p) * risky_value - p * risky_penalty
	if risky_count == 0:
		# A truthful bag earns compensation from the Sheriff when inspected.
		ev += p * float(count) * float(type_penalty[declared])
	else:
		# A smuggler usually has to share part of the upside as a bribe.  Without
		# this friction term the EV model would smuggle almost every hand and
		# get inspected too often.
		var bribe_friction := 0.0
		if difficulty == NORMAL or difficulty == GOOD_GUY:
			bribe_friction = 0.25
		ev -= bribe_friction * p * (risky_value + risky_penalty)
		if risk_bonus > 0.0:
			ev += risk_bonus * risky_value
	return ev


## The merchant's own estimate of how likely the current Sheriff is to open the
## bag.  Used only for planning; never reveals the Sheriff's private data.
func _inspect_prob(view: Dictionary, declared: int, count: int) -> float:
	var p: float = float(INSPECT_BASE[clampi(difficulty, EASY, MAX_DIFFICULTY)])
	if declared >= 0 and declared < n_types and bool(type_legal[declared]):
		if int(type_value[declared]) >= 4:
			p += 0.06
		elif int(type_value[declared]) <= 2:
			p -= 0.02
	p += 0.03 * float(maxi(0, count - 2))
	p += 0.006 * float(maxi(0, int(view.get("round", 1)) - 1))
	return clampf(p, 0.08, 0.78)


# ---------------------------------------------------------------------------
# Declaration phase
# ---------------------------------------------------------------------------


func _decide_declaration(view: Dictionary, my_index: int, me: Dictionary) -> Dictionary:
	var declaration: Dictionary = view.get("declaration", {}) if view.get("declaration") is Dictionary else {}
	if int(declaration.get("current", -1)) != my_index:
		return {}
	var bag := _counts_from(me.get("bag"))
	var count := _sum_counts(bag)
	if count <= 0:
		return {}
	var goods := _plan_goods
	var plan_ok := _plan_round == int(view.get("round", -1)) and _plan_bag_sig == _counts_sig(bag)
	if not plan_ok or goods < 0 or goods >= n_types or not bool(type_legal[goods]):
		goods = _choose_declaration(view, my_index, bag)
	if goods < 0 or goods >= n_types:
		return {}
	return {"type": "declare", "goods": goods, "count": count}


func _choose_declaration(view: Dictionary, my_index: int, bag: Array) -> int:
	if legal_ids.is_empty():
		return -1
	if difficulty == EASY or difficulty == GOOD_GUY:
		var best := -1
		var best_count := 0
		for raw in legal_ids:
			var t := int(raw)
			var count := int(bag[t])
			if count > best_count:
				best = t
				best_count = count
		if best >= 0:
			return best
		return _default_legal_type()
	var best_ev := -1e18
	var best_goods := -1
	for raw in legal_ids:
		var t := int(raw)
		var ev := _bag_ev(view, t, bag)
		if ev > best_ev:
			best_ev = ev
			best_goods = t
	if best_goods < 0:
		return _default_legal_type()
	return best_goods


# ---------------------------------------------------------------------------
# Inspection phase
# ---------------------------------------------------------------------------


func _decide_inspection(view: Dictionary, my_index: int) -> Dictionary:
	var inspection: Dictionary = view.get("inspection", {}) if view.get("inspection") is Dictionary else {}
	var sheriff := int(view.get("sheriff", -1))
	var target := int(inspection.get("target", -1))
	if my_index == sheriff:
		if target == -1:
			return _choose_target(view, my_index, inspection)
		return _sheriff_turn(view, my_index, target, inspection)
	if target == my_index:
		return _merchant_offer_turn(view, my_index)
	return {}


func _choose_target(view: Dictionary, my_index: int, inspection: Dictionary) -> Dictionary:
	var unresolved_raw: Variant = inspection.get("unresolved", [])
	if not (unresolved_raw is Array):
		return {}
	var unresolved: Array = unresolved_raw
	var candidates: Array = []
	var total_players := _player_count(view)
	for raw in unresolved:
		var t := int(raw)
		if t < 0 or t >= total_players or t == my_index:
			continue
		candidates.append(t)
	if candidates.is_empty():
		return {}
	if difficulty == EASY or difficulty == GAMBLER:
		# Easy picks at random; the gambler also follows his gut (or the
		# loudest declaration) instead of maximising expected value.
		return {"type": "select_target", "target": int(candidates[rng.randi_range(0, candidates.size() - 1)])}
	var round_number := int(view.get("round", 0))
	var best_target := int(candidates[0])
	var best_score := -1e18
	for raw in candidates:
		var t := int(raw)
		var p := _suspicion(view, my_index, t)
		var ev := _inspect_ev(view, my_index, t, p)
		var score := ev
		if _cancelled_keys.has("%d:%d" % [round_number, t]):
			score -= 100.0
		if difficulty == NORMAL:
			score += rng.randf_range(-1.0, 1.0)
		elif difficulty == GOOD_GUY:
			score += rng.randf_range(-0.6, 0.6)
		elif difficulty == MASTER:
			score += rng.randf_range(-0.1, 0.1)
		else:
			score += rng.randf_range(-0.25, 0.25)
		if score > best_score:
			best_score = score
			best_target = t
	return {"type": "select_target", "target": best_target}


func _player_count(view: Dictionary) -> int:
	var players_raw: Variant = view.get("players", [])
	if players_raw is Array:
		return (players_raw as Array).size()
	return 0


func _sheriff_turn(view: Dictionary, my_index: int, target: int, inspection: Dictionary) -> Dictionary:
	var offer_raw: Variant = inspection.get("offer")
	if offer_raw is Dictionary and bool((offer_raw as Dictionary).get("active", false)):
		return _sheriff_response(view, my_index, target, offer_raw)

	# No active offer yet.  Give the merchant exactly one poll cycle to offer;
	# then resolve the bag (or cancel once when other bags still wait).
	var key := "wait:%d:%d:%d:%d" % [int(view.get("round", 0)), my_index, target, _log_size(view)]
	if _sheriff_wait_key != key:
		_sheriff_wait_key = key
		_sheriff_wait_count = 1
		return {}
	_sheriff_wait_count += 1
	var round_number := int(view.get("round", 0))
	var cancel_key := "%d:%d" % [round_number, target]
	if difficulty >= NORMAL and not _cancelled_keys.has(cancel_key):
		var unresolved_raw: Variant = inspection.get("unresolved", [])
		if unresolved_raw is Array and (unresolved_raw as Array).size() > 1:
			_cancelled_keys[cancel_key] = true
			return {"type": "cancel_target"}
	return _sheriff_no_offer_choice(view, my_index, target)


func _merchant_offer_turn(view: Dictionary, my_index: int) -> Dictionary:
	var inspection: Dictionary = view.get("inspection", {}) if view.get("inspection") is Dictionary else {}
	var offer_raw: Variant = inspection.get("offer")
	if offer_raw is Dictionary and bool((offer_raw as Dictionary).get("active", false)):
		return {}
	var key := "offer:%d:%d:%d:%d" % [int(view.get("round", 0)), int(view.get("sheriff", -1)), my_index, _log_size(view)]
	if _last_offer_key == key:
		return {}
	_last_offer_key = key
	return _build_offer(view, my_index)


func _merchant_bag_info(view: Dictionary, my_index: int) -> Dictionary:
	var me := _player(view, my_index)
	var declaration_raw: Variant = me.get("declaration")
	if not (declaration_raw is Dictionary):
		return {}
	var declaration: Dictionary = declaration_raw
	var declared := int(declaration.get("goods", -1))
	var count := int(declaration.get("count", 0))
	if declared < 0 or declared >= n_types or count <= 0:
		return {}
	var bag := _counts_from(me.get("bag"))
	var risky_value := 0.0
	var risky_penalty := 0.0
	var risky_count := 0
	for t in range(n_types):
		var copies := int(bag[t])
		if copies <= 0 or t == declared:
			continue
		risky_value += float(copies) * float(type_value[t])
		risky_penalty += float(copies) * float(type_penalty[t])
		risky_count += copies
	return {
		"declared": declared,
		"count": count,
		"bag": bag,
		"risky_value": risky_value,
		"risky_penalty": risky_penalty,
		"risky_count": risky_count,
	}


func _build_offer(view: Dictionary, my_index: int) -> Dictionary:
	var zero := _zero_counts()
	var action := {
		"type": "offer",
		"gold": 0,
		"stand_goods": zero.duplicate(),
		"bag_goods": zero.duplicate(),
	}
	var info := _merchant_bag_info(view, my_index)
	if info.is_empty():
		return action
	var declared := int(info["declared"])
	var count := int(info["count"])
	var bag: Array = info["bag"]
	var risky_count := int(info["risky_count"])
	if risky_count <= 0:
		# A truthful merchant does not need to bribe: inspection even pays
		# compensation.  The zero offer still marks "decision made" for the host.
		return action
	var me := _player(view, my_index)
	var trade_gold := int(me.get("gold", 0))
	var stand := _counts_from(me.get("stand"))

	if difficulty == EASY:
		if rng.randf() < 0.58:
			if trade_gold > 0:
				action["gold"] = mini(trade_gold, rng.randi_range(1, 3))
			if rng.randf() < 0.35:
				_promise_bag_goods(action, declared, count, 1 + rng.randi_range(0, 1))
			if int(action["gold"]) == 0 and rng.randf() < 0.4:
				_add_stand_goods(action, stand, float(2 + rng.randi_range(0, 2)))
		return action

	if difficulty == GOOD_GUY:
		# Good guys rarely bribe; when they do it is a small sincere gold tip
		# (occasionally promising a declared bag card that really exists).
		if rng.randf() < 0.28 and trade_gold > 0:
			action["gold"] = mini(trade_gold, rng.randi_range(1, 4))
			if rng.randf() < 0.25 and int(bag[declared]) > 0 and count > 0:
				_promise_bag_goods(action, declared, count, 1)
		return action

	var p := _expected_inspect_rate(view, my_index)
	var exposure := float(info["risky_value"]) + float(info["risky_penalty"])
	var budget := p * exposure * 0.82
	if difficulty == NORMAL:
		budget = p * exposure * 0.62
	elif difficulty == MASTER:
		budget = _master_offer_budget(view, my_index, info)
	elif difficulty == GAMBLER:
		# Reckless overbid: far above the EV price, plus a flat boast premium.
		budget = p * exposure * 1.25 + 2.0
	var gold_cap := trade_gold
	if trade_gold <= 10 and difficulty != GAMBLER:
		gold_cap = maxi(0, trade_gold - 1)
	var gold_offer := mini(gold_cap, roundi(budget))
	if gold_offer <= 0 and gold_cap > 0 and budget >= 1.2:
		gold_offer = 1
	action["gold"] = gold_offer
	var remaining_budget := budget - float(gold_offer)

	# Gold is the primary bribe (the Sheriff values it 1:1).  Spend whatever is
	# left of the budget on a declared-goods bag promise (a real promise when
	# copies exist, otherwise a legal bluff) and on stand goods (always real).
	var promise_chance := 0.6
	if difficulty == NORMAL:
		promise_chance = 0.4
	elif difficulty == GAMBLER:
		promise_chance = 0.85
	if remaining_budget >= 2.0 and rng.randf() < promise_chance:
		var want := 1 + rng.randi_range(0, 2)
		if difficulty == NORMAL:
			want = 1 + rng.randi_range(0, 1)
		elif difficulty == GAMBLER:
			want = 2 + rng.randi_range(0, 2)
			if rng.randf() < 0.35:
				# Big boast: promise the whole declared bag size.
				want = count
		var room := mini(count, want)
		var unit_score := _effective_value(declared) * _promise_weight(declared, declared)
		var affordable := int(floor(remaining_budget / maxf(1.0, unit_score)))
		var promise := mini(room, affordable)
		if promise > 0:
			_promise_bag_goods(action, declared, count, promise)
			remaining_budget -= float(promise) * unit_score
	var stand_chance := 0.9 if difficulty == GAMBLER else 0.75
	if remaining_budget >= 1.0 and rng.randf() < stand_chance:
		_add_stand_goods(action, stand, remaining_budget)

	# A small chance of an extra goodwill token when there is spare gold.
	if int(action["gold"]) == 0 and trade_gold > 3 and rng.randf() < 0.35:
		action["gold"] = 1
	return action


## Master merchant: price the bribe against a public-information model of the
## Sheriff's inspect EV (cues + history + offer-active suspicion bump), plus a
## small margin, and never offer more than 92% of the exposure.
func _master_offer_budget(view: Dictionary, my_index: int, info: Dictionary) -> float:
	var exposure := float(info["risky_value"]) + float(info["risky_penalty"])
	if exposure <= 0.0:
		return 0.0
	var p_est := _expected_inspect_rate(view, my_index)
	var budget := p_est * exposure * 0.80
	var p_sheriff := _suspicion(view, my_index, my_index) + 0.30
	p_sheriff = minf(p_sheriff, 0.92)
	var sheriff_ev := _inspect_ev(view, my_index, my_index, p_sheriff)
	budget = maxf(budget, sheriff_ev + 0.2)
	return minf(budget, exposure * 0.92)


func _promise_bag_goods(action: Dictionary, declared: int, declared_count: int, wanted: int) -> void:
	var bag_goods: Array = action["bag_goods"]
	var current := _sum_counts(bag_goods)
	var room := declared_count - current
	if room <= 0:
		return
	var amount := mini(wanted, room)
	if amount <= 0:
		return
	# Promise the declared legal good; never more than the declared bag size.
	# The promise is deliberately allowed to exceed what is really in the bag
	# (the rules allow bluffing: only cards actually present are ever paid).
	bag_goods[declared] = int(bag_goods[declared]) + amount


func _add_stand_goods(action: Dictionary, stand: Array, budget: float) -> void:
	var offer_stand: Array = action["stand_goods"]
	var remaining := budget
	var order: Array = []
	for t in range(n_types):
		order.append(t)
	order.sort_custom(_compare_type_by_value_asc)
	for raw in order:
		if remaining < 1.0:
			break
		var t := int(raw)
		var available := int(stand[t]) - int(offer_stand[t])
		if available <= 0:
			continue
		var unit := maxf(1.0, float(type_value[t]))
		var can_take := mini(available, int(floor(remaining / unit)))
		if can_take <= 0:
			continue
		offer_stand[t] = int(offer_stand[t]) + can_take
		remaining -= float(can_take) * unit


## How much the Sheriff trusts a promise of one bag card of type `t`.
func _promise_weight(t: int, declared: int) -> float:
	if t == declared:
		return 0.75
	if t >= 0 and t < n_types and bool(type_legal[t]):
		return 0.30
	return 0.45


func _offer_score(view: Dictionary, target: int, offer: Dictionary, promise_trust: float = 1.0) -> float:
	var total := float(int(offer.get("gold", 0)))
	var stand_goods := _counts_from(offer.get("stand_goods", []))
	var bag_goods := _counts_from(offer.get("bag_goods", []))
	var target_view := _player(view, target)
	var declared := -1
	var declaration_raw: Variant = target_view.get("declaration")
	if declaration_raw is Dictionary:
		declared = int((declaration_raw as Dictionary).get("goods", -1))
	for t in range(n_types):
		var copies := int(stand_goods[t])
		if copies > 0:
			total += float(copies) * _effective_value(t)
		var promised := int(bag_goods[t])
		if promised > 0:
			# Bag promises are only paid if the card really is in the bag.
			total += float(promised) * _effective_value(t) * _promise_weight(t, declared) * promise_trust
	return total


func _expected_inspect_rate(view: Dictionary, my_index: int) -> float:
	var info := _merchant_bag_info(view, my_index)
	if info.is_empty():
		return 0.35
	var base := _inspect_prob(view, int(info["declared"]), int(info["count"]))
	_ensure_history(view)
	var sheriff := int(view.get("sheriff", -1))
	var stats := _sheriff_history(sheriff)
	var decisions := int(stats.get("inspections", 0)) + int(stats.get("accepted", 0)) + int(stats.get("free_passes", 0))
	var weight := 0.0
	match difficulty:
		NORMAL:
			weight = 0.35
		HARD:
			weight = 0.55
		MASTER:
			weight = 0.65
		GAMBLER:
			weight = 0.25
		GOOD_GUY:
			weight = 0.35
	if weight > 0.0 and decisions >= 2:
		var observed := float(int(stats.get("inspections", 0)) + 1) / float(decisions + 2)
		base = lerpf(base, observed, weight)
	return clampf(base, 0.05, 0.9)


## Probability that the current target is lying, from public cues + history.
func _suspicion(view: Dictionary, my_index: int, target: int) -> float:
	var target_view := _player(view, target)
	var declaration_raw: Variant = target_view.get("declaration")
	if not (declaration_raw is Dictionary):
		return 0.30
	var declaration: Dictionary = declaration_raw
	var declared := int(declaration.get("goods", -1))
	var count := int(declaration.get("count", 0))
	var p := 0.34
	if difficulty == EASY:
		p = 0.27
	elif difficulty == GOOD_GUY:
		p = 0.28
	elif difficulty == GAMBLER:
		p = 0.36
	if difficulty == EASY or difficulty == GOOD_GUY:
		p += 0.02 * float(maxi(0, count - 2))
		if declared >= 0 and declared < n_types and bool(type_legal[declared]) and int(type_value[declared]) >= 4:
			p += 0.05
		if difficulty == GOOD_GUY:
			# The good guy rarely reads an offer as a sign of guilt.
			var early_inspection: Dictionary = view.get("inspection", {}) if view.get("inspection") is Dictionary else {}
			var early_offer: Variant = early_inspection.get("offer")
			if early_offer is Dictionary and bool((early_offer as Dictionary).get("active", false)):
				p += 0.04
		return clampf(p, 0.05, 0.8)

	_ensure_history(view)
	var global_lies := 0
	var global_truths := 0
	for raw in _history_player_stats.values():
		if raw is Dictionary:
			global_lies += int((raw as Dictionary).get("lies", 0))
			global_truths += int((raw as Dictionary).get("truths", 0))
	var prior := 0.40
	if global_lies + global_truths >= 3:
		prior = clampf(float(global_lies + 1) / float(global_lies + global_truths + 2), 0.2, 0.7)
	var stats := _player_history(target)
	var lies := int(stats.get("lies", 0))
	var truths := int(stats.get("truths", 0))
	if difficulty == HARD or difficulty == MASTER:
		var prior_strength := 2.5
		p = (float(lies) + prior * prior_strength) / (float(lies + truths) + prior_strength)
	else:
		var observed_rate := float(lies + 1) / float(lies + truths + 2)
		var confidence := float(lies + truths) / float(lies + truths + 2)
		p = lerpf(prior, observed_rate, 0.35 * confidence)

	p += 0.03 * float(maxi(0, count - 2))
	if declared >= 0 and declared < n_types and bool(type_legal[declared]):
		if int(type_value[declared]) >= 4:
			p += 0.05
		elif int(type_value[declared]) <= 2:
			p -= 0.02
	var target_gold := int(target_view.get("gold", 0))
	if target_gold <= 8 and count >= 3:
		p += 0.04
	var contraband_seen := int(target_view.get("contraband_count", 0))
	if contraband_seen >= 2:
		p += 0.03
	p += 0.006 * float(maxi(0, int(view.get("round", 1)) - 1))
	var inspection: Dictionary = view.get("inspection", {}) if view.get("inspection") is Dictionary else {}
	var offer_raw: Variant = inspection.get("offer")
	if offer_raw is Dictionary and bool((offer_raw as Dictionary).get("active", false)):
		var offer: Dictionary = offer_raw
		# Our truthful merchants never offer a bribe, so a real offer is a
		# strong (but not certain) tell.  Hard/master react strongly; gambler
		# barely reads it; normal moderately; easy/good guy not at all (early).
		if difficulty == HARD:
			p += 0.28
		elif difficulty == MASTER:
			p += 0.30
		elif difficulty == GAMBLER:
			p += 0.08
		else:
			p += 0.16
		if int(offer.get("gold", 0)) >= 6:
			p += 0.04
	return clampf(p, 0.06, 0.92)


func _inspect_ev(view: Dictionary, my_index: int, target: int, p: float) -> float:
	var target_view := _player(view, target)
	var declaration_raw: Variant = target_view.get("declaration")
	if not (declaration_raw is Dictionary):
		return 0.0
	var declaration: Dictionary = declaration_raw
	var declared := int(declaration.get("goods", -1))
	var count := int(declaration.get("count", 0))
	if count <= 0 or declared < 0 or declared >= n_types:
		return 0.0
	var compensation := float(count) * float(type_penalty[declared])
	var factor := 0.86
	match difficulty:
		EASY:
			factor = 0.74
		NORMAL:
			factor = 0.80
		HARD:
			factor = 0.86
		MASTER:
			factor = 0.90
		GAMBLER:
			factor = 0.90
		GOOD_GUY:
			factor = 0.80
	var fine_if_lie := float(count) * _avg_contraband_penalty() * factor
	return p * fine_if_lie - (1.0 - p) * compensation


func _sheriff_response(view: Dictionary, my_index: int, target: int, offer: Dictionary) -> Dictionary:
	var p := _suspicion(view, my_index, target)
	var inspect_ev := _inspect_ev(view, my_index, target, p)
	var promise_trust := 1.0
	if difficulty == MASTER:
		# Master reads the target's public inspection history: a caught liar's
		# bag promises are discounted, a twice-verified honest seat is trusted.
		_ensure_history(view)
		var history_stats := _player_history(target)
		var caught_lies := int(history_stats.get("lies", 0))
		var caught_truths := int(history_stats.get("truths", 0))
		if caught_lies > caught_truths:
			promise_trust = 0.6
		elif caught_truths >= 2 and caught_lies == 0:
			promise_trust = 1.15
	var offer_score := _offer_score(view, target, offer, promise_trust)
	if difficulty == EASY:
		# Easy Sheriffs happily take almost any bribe and only rarely dig in.
		if offer_score >= 1.0 and not (p >= 0.62 and rng.randf() < 0.35):
			return {"type": "accept_offer"}
		if rng.randf() < 0.7:
			return {"type": "inspect", "discard_pile": 0}
		return {"type": "pass"}
	if difficulty == GOOD_GUY:
		# Trusting Sheriff: accepts reasonable offers, only opens clearly bad bags.
		if offer_score >= 0.25 and offer_score >= inspect_ev - 1.5:
			return {"type": "accept_offer"}
		if inspect_ev > 0.8:
			return {"type": "inspect", "discard_pile": 0}
		if offer_score >= 0.25:
			return {"type": "accept_offer"}
		return {"type": "pass"}
	if difficulty == NORMAL:
		inspect_ev += rng.randf_range(-0.4, 0.4)
		if offer_score >= 0.25 and offer_score >= inspect_ev:
			return {"type": "accept_offer"}
		if inspect_ev > 0.15:
			return {"type": "inspect", "discard_pile": 0}
		if offer_score >= 0.25:
			return {"type": "accept_offer"}
		return {"type": "pass"}
	if difficulty == GAMBLER:
		# Thrill-seeking Sheriff: takes a big offer on impulse, then falls back
		# to speculative bag-opening ("let's see what is inside").
		if offer_score >= 8.0 and rng.randf() < 0.55:
			return {"type": "accept_offer"}
		if offer_score >= 3.0 and rng.randf() < 0.35:
			return {"type": "accept_offer"}
		if inspect_ev > 0.0 or rng.randf() < 0.65:
			return {"type": "inspect", "discard_pile": 0}
		if offer_score >= 0.25:
			return {"type": "accept_offer"}
		return {"type": "pass"}
	if difficulty == MASTER:
		# Master: compare the history-adjusted offer value against a sharper
		# inspect EV (factor 0.90); no arbitrary tolerance either way.
		if offer_score > 0.05 and offer_score >= inspect_ev:
			return {"type": "accept_offer"}
		if inspect_ev > 0.05:
			return {"type": "inspect", "discard_pile": 0}
		if offer_score > 0.05:
			return {"type": "accept_offer"}
		return {"type": "pass"}
	# Hard: near-rational comparison of the bribe against the inspection EV.
	if offer_score > 0.05 and offer_score >= inspect_ev:
		return {"type": "accept_offer"}
	if inspect_ev > 0.05:
		return {"type": "inspect", "discard_pile": 0}
	if offer_score > 0.05:
		return {"type": "accept_offer"}
	return {"type": "pass"}


func _sheriff_no_offer_choice(view: Dictionary, my_index: int, target: int) -> Dictionary:
	var p := _suspicion(view, my_index, target)
	var inspect_ev := _inspect_ev(view, my_index, target, p)
	if difficulty == EASY:
		if (p >= 0.6 and rng.randf() < 0.5) or rng.randf() < 0.12:
			return {"type": "inspect", "discard_pile": 0}
		return {"type": "pass"}
	if difficulty == GOOD_GUY:
		# Trusting Sheriff: rarely opens a bag without a strong reason.
		if inspect_ev > 1.0 or (inspect_ev > 0.0 and rng.randf() < 0.35) or (inspect_ev > -0.7 and rng.randf() < 0.08):
			return {"type": "inspect", "discard_pile": 0}
		return {"type": "pass"}
	if difficulty == NORMAL:
		if inspect_ev > 0.3 or (inspect_ev > -0.5 and rng.randf() < 0.35):
			return {"type": "inspect", "discard_pile": 0}
		return {"type": "pass"}
	if difficulty == GAMBLER:
		# Speculative inspections: opens even when the EV is slightly negative.
		if inspect_ev > -1.5 or rng.randf() < 0.5:
			return {"type": "inspect", "discard_pile": 0}
		return {"type": "pass"}
	if difficulty == MASTER:
		if inspect_ev > 0.0:
			return {"type": "inspect", "discard_pile": 0}
		return {"type": "pass"}
	if inspect_ev > 0.05:
		return {"type": "inspect", "discard_pile": 0}
	return {"type": "pass"}


# ---------------------------------------------------------------------------
# Pending debt payment (priority over every phase)
# ---------------------------------------------------------------------------


func _decide_pay_debt(view: Dictionary, my_index: int, pending: Dictionary) -> Dictionary:
	var me := _player(view, my_index)
	var stand := _counts_from(me.get("stand"))
	var remaining := int(pending.get("remaining", 0))
	var goods := _zero_counts()
	if remaining <= 0:
		return {"type": "pay_debt", "goods": goods}

	var legal_total := 0
	for raw in legal_ids:
		var t := int(raw)
		legal_total += int(stand[t]) * int(type_value[t])

	if legal_total >= remaining:
		# Enough legal goods: may only hand over legal goods, value >= debt.
		var picked := _min_value_subset(stand, legal_ids, remaining)
		if bool(picked.get("found", false)):
			return {"type": "pay_debt", "goods": picked["counts"]}
		for raw in legal_ids:
			goods[int(raw)] = int(stand[int(raw)])
		return {"type": "pay_debt", "goods": goods}

	# Not enough legal value: all legal goods must be handed over first.
	for raw in legal_ids:
		var t2 := int(raw)
		goods[t2] = int(stand[t2])
	var difference := remaining - legal_total
	var contraband_ids: Array = []
	var contraband_total := 0
	for t in range(n_types):
		if not bool(type_legal[t]):
			contraband_ids.append(t)
			contraband_total += int(stand[t]) * int(type_value[t])
	if contraband_total < difference:
		for t in contraband_ids:
			goods[int(t)] = int(stand[int(t)])
		return {"type": "pay_debt", "goods": goods}
	var picked2 := _min_value_subset(stand, contraband_ids, difference)
	if bool(picked2.get("found", false)):
		var chosen: Array = picked2["counts"]
		for t in contraband_ids:
			goods[int(t)] = int(chosen[int(t)])
	else:
		for t in contraband_ids:
			goods[int(t)] = int(stand[int(t)])
	return {"type": "pay_debt", "goods": goods}


## Minimal-total-value subset of the available cards whose value is >= need.
## Returns {"found": bool, "total": int, "counts": Array}.
func _min_value_subset(stand: Array, type_indices: Array, need: int) -> Dictionary:
	var result := {"found": false, "total": 0, "counts": _zero_counts()}
	if need <= 0:
		result["found"] = true
		return result
	var items: Array = []
	var max_unit := 0
	for raw in type_indices:
		var t := int(raw)
		var copies := int(stand[t])
		if copies > 0:
			max_unit = maxi(max_unit, int(type_value[t]))
			for _i in range(copies):
				items.append(t)
	if items.is_empty():
		return result
	var cap := need + max_unit - 1
	var reachable: Array = []
	reachable.resize(cap + 1)
	reachable.fill(false)
	var prev_sum: Array = []
	prev_sum.resize(cap + 1)
	prev_sum.fill(-1)
	var used_type: Array = []
	used_type.resize(cap + 1)
	used_type.fill(-1)
	reachable[0] = true
	for raw in items:
		var t2 := int(raw)
		var unit := int(type_value[t2])
		if unit <= 0:
			continue
		for s in range(cap, unit - 1, -1):
			if not bool(reachable[s]) and bool(reachable[s - unit]):
				reachable[s] = true
				prev_sum[s] = s - unit
				used_type[s] = t2
	var target := -1
	for s in range(need, cap + 1):
		if bool(reachable[s]):
			target = s
			break
	if target < 0:
		return result
	var counts := _zero_counts()
	var cursor := target
	while cursor > 0:
		var used := int(used_type[cursor])
		if used < 0:
			break
		counts[used] = int(counts[used]) + 1
		cursor = int(prev_sum[cursor])
	result["found"] = true
	result["total"] = target
	result["counts"] = counts
	return result
