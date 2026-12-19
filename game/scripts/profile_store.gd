extends RefCounted
## Local player profile: lifetime stats, last-10 games and ~8 achievements.
## No server, no account: everything lives in user://profile_stats.cfg.
##
## Usage (at game over, after the view reaches phase "game_over"):
##   const ProfileStore = preload("res://scripts/profile_store.gd")
##   var newly_unlocked: Array = ProfileStore.record_game(view, Net.my_index, game_key)
##   var stats: Dictionary = ProfileStore.get_stats()
##   var achievements: Array = ProfileStore.get_achievements()
##   ProfileStore.reset_stats()
##
## `game_key` must identify the match (e.g. "%d-%d" % [session_started_unix, round]).
## Calling record_game again with the same key is a no-op and returns [].
## If game_key is empty a deterministic key is derived from the final view, so
## repeated calls for the same view are still idempotent.
##
## All derivation is defensive: missing options/log/bots/stand fields, 8-slot
## base stands and 15-slot Royal stands are handled without crashing.

const DATA_PATH := "user://profile_stats.cfg"
const SECTION := "profile"
const DATA_VERSION := 1
const MAX_RECENT := 10
const MAX_SEEN_KEYS := 120

## Achievement thresholds (also shown in the achievement description below).
const TYCOON_TOTAL := 120
const ROYAL_COLLECTOR_TYPES := 3
const WIN_STREAK_TARGET := 3

## Mirrors the 15-card catalog in ui_kit.gd / the native engine (indices 8..14
## are Royal Goods). Kept local so the store stays independent of other scripts.
const CARD_VALUES := [2, 3, 3, 4, 6, 7, 8, 9, 4, 6, 6, 9, 6, 9, 8]
const ROYAL_FIRST_TYPE := 8
const ROYAL_LAST_TYPE := 14

const ACHIEVEMENTS := [
	{"id": "first_game", "name": "初来乍到", "glyph": "初", "description": "完成第一局游戏。"},
	{"id": "first_win", "name": "首胜", "glyph": "胜", "description": "第一次赢得一局游戏。"},
	{"id": "win_streak_3", "name": "三连胜", "glyph": "焰", "description": "连续赢得 3 局游戏。"},
	{"id": "tycoon", "name": "大富翁", "glyph": "金", "description": "单局总分达到 %d。" % TYCOON_TOTAL},
	{"id": "royal_collector", "name": "皇家收藏家", "glyph": "冠", "description": "单局摊位上集齐至少 %d 种皇家货物。" % ROYAL_COLLECTOR_TYPES},
	{"id": "lie_detector", "name": "神探", "glyph": "眼", "description": "作为关长，开袋查获一次说谎的商人。"},
	{"id": "honest_merchant", "name": "诚实商人", "glyph": "诚", "description": "被关长检查时完全如实申报。"},
	{"id": "solo_player", "name": "单人玩家", "glyph": "独", "description": "在一局只有电脑对手的游戏里完成对局。"},
]

static var _data_path: String = DATA_PATH
static var _state: Dictionary = {}
static var _loaded: bool = false


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Point the store at another user:// file (tests / profiles). Resets the
## in-memory cache; the default remains user://profile_stats.cfg.
static func set_data_path(path: String) -> void:
	_data_path = path if not path.is_empty() else DATA_PATH
	_loaded = false
	_state = {}


static func data_path() -> String:
	return _data_path


## Drop the in-memory cache and re-read the file on next use.
## (Named reload_from_disk, not reload(): Script has a built-in reload().)
static func reload_from_disk() -> void:
	_loaded = false
	_state = {}


## Record one finished game. Returns the achievements unlocked by THIS game
## (array of dictionaries: id/name/glyph/description/unlocked/unlocked_at/
## unlocked_text). Duplicate game_key returns [] and changes nothing.
## Non-game-over or malformed views are ignored and return [].
static func record_game(view: Dictionary, my_index: int = -1, game_key: String = "") -> Array:
	_ensure_loaded()
	var game_over: Dictionary = _dict_or_empty(view.get("game_over", {}))
	var scoreboard: Array = _array_or_empty(game_over.get("scoreboard", []))
	if scoreboard.is_empty():
		return []
	var seat: int = _resolve_seat(view, my_index)
	if seat < 0:
		return []
	var row: Dictionary = _find_score_row(scoreboard, seat)
	if row.is_empty():
		return []
	var key: String = game_key.strip_edges()
	if key.is_empty():
		key = _fallback_key(view, scoreboard, seat)
	var seen_keys: Array = _state["seen_keys"] as Array
	for seen in seen_keys:
		if str(seen) == key:
			return []

	var options: Dictionary = _dict_or_empty(view.get("options", {}))
	var winners: Array = _array_or_empty(game_over.get("winners", []))
	var player_count: int = int(view.get("player_count", 0))
	if player_count <= 0:
		player_count = scoreboard.size()
	player_count = maxi(player_count, scoreboard.size())
	var won: bool = _is_winner(seat, row, winners)
	var rank: int = int(row.get("rank", 0))
	if rank <= 0:
		rank = _rank_from_scoreboard(scoreboard, seat)
	rank = maxi(1, rank)

	var stand: Array = _array_or_empty(row.get("stand", []))
	var gold: int = int(row.get("gold", 0))
	var goods_value: int = int(row.get("goods_value", _stand_value(stand)))
	var bonus: int = int(row.get("bonus", 0))
	var total: int = int(row.get("total", gold + goods_value + bonus))
	var royal_kinds: int = _count_royal_types(stand)
	var royal: bool = bool(options.get("use_royal_goods", false))
	if not options.has("use_royal_goods") and royal_kinds > 0:
		royal = true
	var mode: Dictionary = _describe_mode(view, options, royal)
	var now_unix: int = int(Time.get_unix_time_from_system())
	var time_text: String = _format_time(now_unix)

	var entry: Dictionary = {
		"key": key,
		"time_unix": now_unix,
		"time_text": time_text,
		"player_count": player_count,
		"rank": rank,
		"total": total,
		"won": won,
		"mode": str(mode.get("mode", "标准")),
		"mode_detail": str(mode.get("mode_detail", "基础规则")),
		"royal": royal,
		"gold": gold,
		"goods_value": goods_value,
		"bonus": bonus,
		"legal_count": int(row.get("legal_count", 0)),
		"contraband_count": int(row.get("contraband_count", 0)),
	}

	# Lifetime counters.
	_state["games_played"] = int(_state["games_played"]) + 1
	var current_streak: int = int(_state["current_streak"])
	if won:
		_state["wins"] = int(_state["wins"]) + 1
		current_streak += 1
	else:
		current_streak = 0
	_state["current_streak"] = current_streak
	_state["best_streak"] = maxi(int(_state["best_streak"]), current_streak)
	_state["best_total"] = maxi(int(_state["best_total"]), total)
	_state["total_score"] = int(_state["total_score"]) + total
	if royal:
		_state["royal_games"] = int(_state["royal_games"]) + 1

	var recent: Array = _state["recent_games"] as Array
	recent.insert(0, entry)
	while recent.size() > MAX_RECENT:
		recent.pop_back()
	seen_keys.append(key)
	while seen_keys.size() > MAX_SEEN_KEYS:
		seen_keys.pop_front()
	_state["seen_keys"] = seen_keys

	# Derive achievements from this game's view + cumulative counters.
	var log_events: Array = _array_or_empty(view.get("log", []))
	var log_info: Dictionary = _analyse_log(log_events, seat)
	var bots: Array = _array_or_empty(view.get("bots", []))
	var solo: bool = _is_solo_game(view, seat, player_count, bots)
	var unlocked_map: Dictionary = _state["achievements"] as Dictionary
	var newly_unlocked: Array = []
	for achievement_value in ACHIEVEMENTS:
		var achievement: Dictionary = achievement_value as Dictionary
		var achievement_id: String = str(achievement.get("id", ""))
		if unlocked_map.has(achievement_id):
			continue
		if not _achievement_condition(achievement_id, int(_state["games_played"]), int(_state["wins"]), int(_state["best_streak"]), int(_state["best_total"]), royal_kinds, int(log_info.get("caught_lies", 0)), int(log_info.get("truthful_inspections", 0)), solo):
			continue
		var record: Dictionary = {"at": now_unix, "text": time_text}
		unlocked_map[achievement_id] = record
		newly_unlocked.append(_achievement_entry(achievement, true, now_unix, time_text))
	_state["achievements"] = unlocked_map

	_save_state()
	return newly_unlocked


## Full stats snapshot (safe to mutate; returns copies).
static func get_stats() -> Dictionary:
	_ensure_loaded()
	var games: int = int(_state["games_played"])
	var wins: int = int(_state["wins"])
	var rate: float = 0.0
	if games > 0:
		rate = float(wins) / float(games)
	var percent: float = snappedf(rate * 100.0, 0.1)
	var recent: Array = (_state["recent_games"] as Array).duplicate(true)
	var unlocked_map: Dictionary = _state["achievements"] as Dictionary
	var unlocked_count: int = 0
	for achievement_value in ACHIEVEMENTS:
		if unlocked_map.has(str((achievement_value as Dictionary).get("id", ""))):
			unlocked_count += 1
	return {
		"games_played": games,
		"wins": wins,
		"losses": maxi(0, games - wins),
		"win_rate": rate,
		"win_rate_percent": percent,
		"win_rate_text": "%.1f%%" % percent,
		"current_streak": int(_state["current_streak"]),
		"best_streak": int(_state["best_streak"]),
		"best_total": int(_state["best_total"]),
		"total_score": int(_state["total_score"]),
		"royal_games": int(_state["royal_games"]),
		"recent_games": recent,
		"achievements_unlocked": unlocked_count,
		"achievements_total": ACHIEVEMENTS.size(),
		"data_path": _data_path,
	}


## All achievements in display order, unlocked or not.
## Each entry: id, name, glyph, description, unlocked, unlocked_at, unlocked_text.
static func get_achievements() -> Array:
	_ensure_loaded()
	var unlocked_map: Dictionary = _state["achievements"] as Dictionary
	var result: Array = []
	for achievement_value in ACHIEVEMENTS:
		var achievement: Dictionary = achievement_value as Dictionary
		var achievement_id: String = str(achievement.get("id", ""))
		var record: Dictionary = _normalize_unlock_record(unlocked_map.get(achievement_id, null))
		var is_unlocked: bool = not record.is_empty()
		result.append(_achievement_entry(achievement, is_unlocked, int(record.get("at", 0)), str(record.get("text", ""))))
	return result


## One achievement entry (same shape as get_achievements() elements).
static func get_achievement(achievement_id: String) -> Dictionary:
	for entry_value in get_achievements():
		var entry: Dictionary = entry_value as Dictionary
		if str(entry.get("id", "")) == achievement_id:
			return entry
	return {}


## Wipe stats, recent games and achievements (keeps the file but resets it).
static func reset_stats() -> void:
	_ensure_loaded()
	_state = _default_state()
	_save_state()


static func achievement_count() -> int:
	return ACHIEVEMENTS.size()


# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

static func _default_state() -> Dictionary:
	return {
		"version": DATA_VERSION,
		"games_played": 0,
		"wins": 0,
		"current_streak": 0,
		"best_streak": 0,
		"best_total": 0,
		"total_score": 0,
		"royal_games": 0,
		"recent_games": [],
		"achievements": {},
		"seen_keys": [],
	}


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_state = _default_state()
	var config := ConfigFile.new()
	if config.load(_data_path) != OK:
		return
	_state["games_played"] = maxi(0, _read_int(config, "games_played"))
	_state["wins"] = clampi(_read_int(config, "wins"), 0, int(_state["games_played"]))
	_state["current_streak"] = maxi(0, _read_int(config, "current_streak"))
	_state["best_streak"] = maxi(int(_state["current_streak"]), _read_int(config, "best_streak"))
	_state["best_total"] = maxi(0, _read_int(config, "best_total"))
	_state["total_score"] = maxi(0, _read_int(config, "total_score"))
	_state["royal_games"] = clampi(_read_int(config, "royal_games"), 0, int(_state["games_played"]))

	var recent_value: Variant = config.get_value(SECTION, "recent_games", [])
	var recent: Array = []
	if recent_value is Array:
		for raw_value in (recent_value as Array):
			if recent.size() >= MAX_RECENT:
				break
			if raw_value is Dictionary:
				recent.append(_normalize_recent_entry(raw_value as Dictionary))
	_state["recent_games"] = recent

	var unlocked_map: Dictionary = {}
	var achievements_value: Variant = config.get_value(SECTION, "achievements", {})
	if achievements_value is Dictionary:
		for achievement_value in ACHIEVEMENTS:
			var achievement_id: String = str((achievement_value as Dictionary).get("id", ""))
			var record: Dictionary = _normalize_unlock_record((achievements_value as Dictionary).get(achievement_id, null))
			if not record.is_empty():
				unlocked_map[achievement_id] = record
	_state["achievements"] = unlocked_map

	var seen: Array = []
	var seen_value: Variant = config.get_value(SECTION, "seen_keys", [])
	if seen_value is Array:
		for raw_key in (seen_value as Array):
			var key_text: String = str(raw_key)
			if not key_text.is_empty():
				seen.append(key_text)
	while seen.size() > MAX_SEEN_KEYS:
		seen.pop_front()
	_state["seen_keys"] = seen


static func _save_state() -> void:
	var config := ConfigFile.new()
	config.set_value(SECTION, "version", DATA_VERSION)
	config.set_value(SECTION, "games_played", int(_state["games_played"]))
	config.set_value(SECTION, "wins", int(_state["wins"]))
	config.set_value(SECTION, "current_streak", int(_state["current_streak"]))
	config.set_value(SECTION, "best_streak", int(_state["best_streak"]))
	config.set_value(SECTION, "best_total", int(_state["best_total"]))
	config.set_value(SECTION, "total_score", int(_state["total_score"]))
	config.set_value(SECTION, "royal_games", int(_state["royal_games"]))
	config.set_value(SECTION, "recent_games", _state["recent_games"])
	config.set_value(SECTION, "achievements", _state["achievements"])
	config.set_value(SECTION, "seen_keys", _state["seen_keys"])
	config.save(_data_path)


static func _read_int(config: ConfigFile, key: String) -> int:
	var value: Variant = config.get_value(SECTION, key, 0)
	if value is int or value is float:
		return int(value)
	return 0


static func _normalize_recent_entry(raw: Dictionary) -> Dictionary:
	var won: bool = bool(raw.get("won", false))
	var royal: bool = bool(raw.get("royal", false))
	var mode: String = str(raw.get("mode", "皇家" if royal else "标准"))
	var total: int = int(raw.get("total", 0))
	var time_text: String = str(raw.get("time_text", ""))
	return {
		"key": str(raw.get("key", "")),
		"time_unix": int(raw.get("time_unix", 0)),
		"time_text": time_text,
		"player_count": maxi(1, int(raw.get("player_count", 1))),
		"rank": maxi(1, int(raw.get("rank", 1))),
		"total": total,
		"won": won,
		"mode": mode,
		"mode_detail": str(raw.get("mode_detail", "皇家货物" if royal else "基础规则")),
		"royal": royal,
		"gold": int(raw.get("gold", 0)),
		"goods_value": int(raw.get("goods_value", 0)),
		"bonus": int(raw.get("bonus", 0)),
		"legal_count": int(raw.get("legal_count", 0)),
		"contraband_count": int(raw.get("contraband_count", 0)),
	}


static func _normalize_unlock_record(value: Variant) -> Dictionary:
	if not (value is Dictionary):
		return {}
	var raw: Dictionary = value as Dictionary
	var at_value: Variant = raw.get("at", 0)
	var at: int = 0
	if at_value is int or at_value is float:
		at = int(at_value)
	var text: String = str(raw.get("text", ""))
	if at <= 0 and text.is_empty():
		return {}
	if text.is_empty() and at > 0:
		text = _format_time(at)
	return {"at": at, "text": text}


# ---------------------------------------------------------------------------
# Derivation helpers (all defensive)
# ---------------------------------------------------------------------------

static func _achievement_condition(achievement_id: String, games_played: int, wins: int, best_streak: int, best_total: int, royal_kinds: int, caught_lies: int, truthful_inspections: int, solo: bool) -> bool:
	match achievement_id:
		"first_game":
			return games_played >= 1
		"first_win":
			return wins >= 1
		"win_streak_3":
			return best_streak >= WIN_STREAK_TARGET
		"tycoon":
			return best_total >= TYCOON_TOTAL
		"royal_collector":
			return royal_kinds >= ROYAL_COLLECTOR_TYPES
		"lie_detector":
			return caught_lies >= 1
		"honest_merchant":
			return truthful_inspections >= 1
		"solo_player":
			return solo
		_:
			return false


static func _achievement_entry(achievement: Dictionary, unlocked: bool, unlocked_at: int, unlocked_text: String) -> Dictionary:
	return {
		"id": str(achievement.get("id", "")),
		"name": str(achievement.get("name", "")),
		"glyph": str(achievement.get("glyph", "★")),
		"description": str(achievement.get("description", "")),
		"unlocked": unlocked,
		"unlocked_at": unlocked_at,
		"unlocked_text": unlocked_text,
	}


static func _resolve_seat(view: Dictionary, my_index: int) -> int:
	if my_index >= 0:
		return my_index
	var you_value: Variant = view.get("you", -1)
	if you_value is int or you_value is float:
		return int(you_value)
	return -1


static func _find_score_row(scoreboard: Array, seat: int) -> Dictionary:
	for row_value in scoreboard:
		if not (row_value is Dictionary):
			continue
		var row: Dictionary = row_value as Dictionary
		if int(row.get("player", -1)) == seat:
			return row
	return {}


static func _is_winner(seat: int, row: Dictionary, winners: Array) -> bool:
	if not winners.is_empty():
		for winner_value in winners:
			if int(winner_value) == seat:
				return true
		return false
	return int(row.get("rank", 0)) == 1


static func _rank_from_scoreboard(scoreboard: Array, seat: int) -> int:
	for index in range(scoreboard.size()):
		if scoreboard[index] is Dictionary and int((scoreboard[index] as Dictionary).get("player", -1)) == seat:
			return index + 1
	return 1


static func _fallback_key(view: Dictionary, scoreboard: Array, seat: int) -> String:
	var game_over: Dictionary = _dict_or_empty(view.get("game_over", {}))
	var payload: Dictionary = {
		"round": int(view.get("round", 0)),
		"total_rounds": int(view.get("total_rounds", 0)),
		"players": scoreboard.size(),
		"seat": seat,
		"scoreboard": scoreboard,
		"winners": game_over.get("winners", []),
	}
	return "auto:" + JSON.stringify(payload).md5_text()


static func _describe_mode(view: Dictionary, options: Dictionary, royal: bool) -> Dictionary:
	var parts: Array = ["皇家货物" if royal else "基础规则"]
	if bool(options.get("quick_game", false)):
		parts.append("快速局")
	var hand_size: int = int(options.get("hand_size", 6))
	if hand_size == 7:
		parts.append("七张手牌")
	elif hand_size > 0 and hand_size != 6:
		parts.append("%d 张手牌" % hand_size)
	var remove_random: int = int(options.get("remove_random", 0))
	if remove_random > 0:
		parts.append("随机移除 %d 张" % remove_random)
	var timeout: int = int(options.get("turn_timeout", 0))
	if timeout <= 0:
		var net_meta: Dictionary = _dict_or_empty(view.get("net", {}))
		timeout = int(net_meta.get("timeout_seconds", 0))
	if timeout > 0:
		parts.append("限时 %d 秒" % timeout)
	return {
		"mode": "皇家" if royal else "标准",
		"mode_detail": " · ".join(parts),
	}


static func _stand_value(stand: Array) -> int:
	var total: int = 0
	for index in range(mini(stand.size(), CARD_VALUES.size())):
		total += int(stand[index]) * int(CARD_VALUES[index])
	return total


static func _count_royal_types(stand: Array) -> int:
	var kinds: int = 0
	for index in range(ROYAL_FIRST_TYPE, ROYAL_LAST_TYPE + 1):
		if index < stand.size() and int(stand[index]) > 0:
			kinds += 1
	return kinds


## Walk the public log: who was sheriff, who got inspected truthfully, and
## which sheriff caught a lie. The sheriff comes from round_start /
## target_selected events (both public); bag_inspected carries the merchant
## and the truthful flag.
static func _analyse_log(log_events: Array, seat: int) -> Dictionary:
	var caught_lies: int = 0
	var truthful_inspections: int = 0
	var sheriff: int = -1
	for event_value in log_events:
		if not (event_value is Dictionary):
			continue
		var event: Dictionary = event_value as Dictionary
		var event_name: String = str(event.get("event", ""))
		match event_name:
			"round_start":
				sheriff = int(event.get("sheriff", sheriff))
			"target_selected":
				sheriff = int(event.get("sheriff", sheriff))
			"game_start":
				var sheriff_value: Variant = event.get("sheriff", null)
				if sheriff_value is int or sheriff_value is float:
					sheriff = int(sheriff_value)
			"bag_inspected":
				var merchant: int = int(event.get("player", -1))
				var was_truthful: bool = bool(event.get("truthful", true))
				if was_truthful:
					if merchant == seat:
						truthful_inspections += 1
				elif sheriff == seat:
					caught_lies += 1
			_:
				pass
	return {"caught_lies": caught_lies, "truthful_inspections": truthful_inspections}


## True when every other seat is a bot and the local seat is not. `bots` is
## Net._bot_flags() (bool per seat); the "电脑" name prefix is a fallback.
static func _is_solo_game(view: Dictionary, seat: int, player_count: int, bots: Array) -> bool:
	if player_count <= 1 or seat < 0 or seat >= player_count:
		return false
	if seat < bots.size() and bool(bots[seat]):
		return false
	var players: Array = _array_or_empty(view.get("players", []))
	var other_seats: int = player_count - 1
	var other_bots: int = 0
	for index in range(player_count):
		if index == seat:
			continue
		if index < bots.size():
			if bool(bots[index]):
				other_bots += 1
		elif index < players.size() and players[index] is Dictionary:
			var bot_name: String = str((players[index] as Dictionary).get("name", ""))
			if bot_name.begins_with("电脑"):
				other_bots += 1
		else:
			return false
	return other_bots == other_seats


static func _format_time(unix_seconds: int) -> String:
	if unix_seconds <= 0:
		return ""
	var zone: Dictionary = Time.get_time_zone_from_system()
	var bias_minutes: int = int(zone.get("bias", 0))
	var local_seconds: int = unix_seconds + bias_minutes * 60
	var text: String = Time.get_datetime_string_from_unix_time(local_seconds, true)
	if text.length() >= 16:
		return text.substr(0, 16)
	return text


static func _dict_or_empty(value: Variant) -> Dictionary:
	if value is Dictionary:
		return value as Dictionary
	return {}


static func _array_or_empty(value: Variant) -> Array:
	if value is Array:
		return value as Array
	return []
