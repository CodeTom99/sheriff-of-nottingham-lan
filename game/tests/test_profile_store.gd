extends SceneTree
## Headless checks for the local profile store + profile overlay:
##   * stats/streak/best-total/recent-10 derivation from the real game_over view
##     shape (including 15-slot / Royal stands and an 8-slot legacy stand)
##   * 8 achievements: unlock conditions, idempotent game_key, persistence
##   * malformed / in-progress views are ignored; empty game_key and
##     my_index = -1 fall back safely
##   * reset_stats clears everything and allows keys to be reused
##   * overlay: statistics cards, recent games, achievement wall, scroll,
##     close button and Esc (on_close exactly once)
## Everything runs against a TEMP user:// file that is deleted afterwards.
## Run: Godot_v4.8-stable_win64.exe --headless --path game --script res://tests/test_profile_store.gd

const ProfileStore = preload("res://scripts/profile_store.gd")
const ProfileOverlay = preload("res://scripts/profile_overlay.gd")

var _failures: Array = []
var _passes: int = 0
var _closed_count: int = 0
var _test_path := ""


func _initialize() -> void:
	call_deferred("_run")


func _on_overlay_closed() -> void:
	_closed_count += 1


func _check(condition: bool, message: String) -> void:
	if condition:
		_passes += 1
	else:
		_failures.append(message)
		push_error("PROFILE_TEST: " + message)


func _remove_file(path: String) -> void:
	var absolute: String = ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


func _collect_text(node: Node) -> String:
	var parts: Array = []
	if node is Label:
		parts.append((node as Label).text)
	elif node is Button:
		parts.append((node as Button).text)
	elif node is RichTextLabel:
		parts.append((node as RichTextLabel).text)
	for child in node.get_children():
		parts.append(_collect_text(child))
	return "\n".join(parts)


func _newly_ids(entries: Array) -> String:
	var ids: Array = []
	for entry in entries:
		if entry is Dictionary:
			ids.append(str((entry as Dictionary).get("id", "")))
	return ",".join(ids)


func _unlocked_count(achievements: Array) -> int:
	var count: int = 0
	for entry in achievements:
		if entry is Dictionary and bool((entry as Dictionary).get("unlocked", false)):
			count += 1
	return count


func _row(player: int, rank: int, total: int, extra: Dictionary = {}) -> Dictionary:
	var bonus: int = int(extra.get("bonus", 0))
	var gold: int = int(extra.get("gold", maxi(0, total - bonus)))
	var goods_value: int = int(extra.get("goods_value", maxi(0, total - gold - bonus)))
	return {
		"player": player,
		"rank": rank,
		"gold": gold,
		"goods_value": goods_value,
		"bonus": bonus,
		"total": total,
		"legal_count": int(extra.get("legal_count", 4)),
		"contraband_count": int(extra.get("contraband_count", 0)),
		"stand": extra.get("stand", [2, 2, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
		"bonuses": [],
	}


func _view(seat: int, rows: Array, winners: Array, options: Dictionary, log_events: Array, bots: Array, names: Array = []) -> Dictionary:
	var players: Array = []
	for index in range(rows.size()):
		var player_name: String = str(names[index]) if index < names.size() else "玩家%d" % (index + 1)
		players.append({"name": player_name})
	return {
		"phase": "game_over",
		"you": seat,
		"player_count": rows.size(),
		"round": 3,
		"total_rounds": 3,
		"options": options,
		"bots": bots,
		"players": players,
		"log": log_events,
		"game_over": {"scoreboard": rows, "winners": winners},
	}


func _base_options() -> Dictionary:
	return {"use_royal_goods": false, "hand_size": 6, "remove_random": 0}


## Game 1: a loss for seat 1. Some stands use an 8-slot (pre-Royal) shape.
func _game1() -> Dictionary:
	var rows: Array = [
		_row(0, 1, 90, {"gold": 40, "bonus": 20, "goods_value": 30, "stand": [2, 2, 2, 2, 0, 0, 0, 0]}),
		_row(1, 2, 70, {"gold": 30, "bonus": 10, "goods_value": 30, "stand": [1, 2, 2, 2, 0, 0, 0, 0]}),
		_row(2, 3, 60, {"gold": 30, "bonus": 0, "goods_value": 30}),
		_row(3, 4, 50, {"gold": 25, "bonus": 0, "goods_value": 25}),
	]
	return _view(1, rows, [0], _base_options(), [], [false, false, false, false], ["亚瑟", "我", "玛丽", "罗宾"])


## Game 2: first win for seat 1 (two bots + one other human).
func _game2() -> Dictionary:
	var rows: Array = [
		_row(1, 1, 100, {"gold": 45, "bonus": 20, "goods_value": 35}),
		_row(0, 2, 95, {"gold": 40, "bonus": 15, "goods_value": 40}),
		_row(2, 3, 80, {"gold": 40, "bonus": 10, "goods_value": 30}),
		_row(3, 4, 60, {"gold": 30, "bonus": 0, "goods_value": 30}),
	]
	return _view(1, rows, [1], _base_options(), [], [true, false, false, true], ["电脑·罗宾", "我", "玛丽", "电脑·图克"])


## Game 3: second win for seat 1 (streak of two, total below the tycoon bar).
func _game3() -> Dictionary:
	var rows: Array = [
		_row(1, 1, 112, {"gold": 42, "bonus": 30, "goods_value": 40}),
		_row(2, 2, 91, {"gold": 41, "bonus": 20, "goods_value": 30}),
		_row(0, 3, 84, {"gold": 36, "bonus": 18, "goods_value": 30}),
		_row(3, 4, 61, {"gold": 31, "bonus": 0, "goods_value": 30}),
	]
	return _view(1, rows, [1], _base_options(), [], [true, false, false, true], ["电脑·罗宾", "我", "玛丽", "电脑·图克"])


## Game 4: Royal Goods + 7-card hand + removal + timeout, solo vs bots.
## Seat 1 wins with 125, owns 3 distinct Royal types, was truthfully inspected,
## and as sheriff caught a lying merchant.
func _game4() -> Dictionary:
	var royal_stand: Array = [2, 2, 2, 2, 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0]
	var rows: Array = [
		_row(1, 1, 125, {"gold": 50, "bonus": 20, "goods_value": 55, "legal_count": 8, "contraband_count": 3, "stand": royal_stand}),
		_row(0, 2, 104, {"gold": 44, "bonus": 20, "goods_value": 40}),
		_row(2, 3, 88, {"gold": 38, "bonus": 10, "goods_value": 40}),
		_row(3, 4, 73, {"gold": 33, "bonus": 0, "goods_value": 40}),
	]
	var options: Dictionary = {"use_royal_goods": true, "hand_size": 7, "remove_random": 10, "turn_timeout": 60}
	var log_events: Array = [
		{"event": "game_start"},
		{"event": "round_start", "round": 1, "sheriff": 0},
		{"event": "bag_inspected", "player": 1, "truthful": true, "fine": 0},
		{"event": "round_start", "round": 2, "sheriff": 1},
		{"event": "target_selected", "sheriff": 1, "target": 2},
		{"event": "bag_inspected", "player": 2, "truthful": false, "fine": 9},
		{"event": "round_start", "round": 3, "sheriff": 2},
		{"event": "bag_inspected", "player": 0, "truthful": false, "fine": 4},
		{"event": "game_over", "winners": [1]},
	]
	return _view(1, rows, [1], options, log_events, [true, false, true, true], ["电脑·罗宾", "我", "电脑·玛丽", "电脑·图克"])


## A loss for seat 1 (to reset the streak / fill the recent list).
func _loss_game(total: int) -> Dictionary:
	var rows: Array = [
		_row(0, 1, total + 20, {"gold": 40, "bonus": 20, "goods_value": maxi(0, total - 40)}),
		_row(1, 2, total, {"gold": 30, "bonus": 10, "goods_value": maxi(0, total - 40)}),
		_row(2, 3, maxi(10, total - 10), {"gold": 20, "bonus": 0, "goods_value": maxi(0, total - 30)}),
		_row(3, 4, maxi(5, total - 20), {"gold": 15, "bonus": 0, "goods_value": maxi(0, total - 35)}),
	]
	return _view(1, rows, [0], _base_options(), [], [true, false, true, true], ["电脑·罗宾", "我", "电脑·玛丽", "电脑·图克"])


func _press_escape() -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.physical_keycode = KEY_ESCAPE
	event.pressed = true
	Input.parse_input_event(event)


func _run() -> void:
	await process_frame
	_test_path = "user://profile_stats_ux_test_%d.cfg" % OS.get_process_id()
	_remove_file(_test_path)
	ProfileStore.set_data_path(_test_path)
	await process_frame

	var game1: Dictionary = _game1()
	var game2: Dictionary = _game2()
	var game3: Dictionary = _game3()
	var game4: Dictionary = _game4()

	# --- Fresh state ------------------------------------------------------
	var stats: Dictionary = ProfileStore.get_stats()
	_check(int(stats.get("games_played", -1)) == 0, "fresh store should have 0 games")
	_check(int(stats.get("wins", -1)) == 0, "fresh store should have 0 wins")
	_check(int(stats.get("losses", -1)) == 0, "fresh store should have 0 losses")
	_check(str(stats.get("win_rate_text", "")) == "0.0%", "fresh win rate text should be 0.0%")
	_check(int(stats.get("current_streak", -1)) == 0 and int(stats.get("best_streak", -1)) == 0, "fresh streaks should be 0")
	_check(int(stats.get("best_total", -1)) == 0, "fresh best total should be 0")
	_check(int(stats.get("achievements_unlocked", -1)) == 0, "fresh store should have no achievements")
	_check(int(stats.get("achievements_total", -1)) == 8, "should expose 8 achievements")
	_check((stats.get("recent_games", []) as Array).is_empty(), "fresh recent games should be empty")
	_check(not FileAccess.file_exists(_test_path), "reading a fresh store should not create the file yet")
	var initial_achievements: Array = ProfileStore.get_achievements()
	_check(initial_achievements.size() == 8, "get_achievements should return 8 entries")
	for entry_value in initial_achievements:
		var entry: Dictionary = entry_value as Dictionary
		for field in ["id", "name", "glyph", "description", "unlocked", "unlocked_at", "unlocked_text"]:
			_check(entry.has(field), "achievement entry missing field: " + field)
		_check(not bool(entry.get("unlocked", true)), "fresh achievements should all be locked: " + str(entry.get("id", "")))
		_check(not str(entry.get("name", "")).is_empty() and not str(entry.get("description", "")).is_empty(), "achievement should have name + description")

	# --- Overlay on an empty profile --------------------------------------
	var host := Control.new()
	host.name = "ProfileTestHost"
	root.add_child(host)
	await process_frame
	_closed_count = 0
	var empty_value: Variant = ProfileOverlay.show_overlay(host, Callable(self, "_on_overlay_closed"))
	_check(empty_value is Control, "show_overlay should return a Control on an empty profile")
	if empty_value is Control:
		var empty_layer: Control = empty_value as Control
		await process_frame
		await process_frame
		_check(empty_layer.name == "ProfileOverlay", "empty overlay should be named ProfileOverlay")
		_check(empty_layer.find_child("ProfileScroll", true, false) is ScrollContainer, "empty overlay should contain a ScrollContainer")
		var empty_text: String = _collect_text(empty_layer)
		_check(empty_text.contains("我的战绩"), "empty overlay should show its title")
		_check(empty_text.contains("还没有对局记录"), "empty overlay should explain the empty recent list")
		_check(empty_text.contains("未解锁"), "empty overlay should show locked achievement state")
		for entry_value in initial_achievements:
			_check(empty_text.contains(str((entry_value as Dictionary).get("name", ""))), "empty overlay should list achievement: " + str((entry_value as Dictionary).get("name", "")))
		var empty_close: Node = empty_layer.find_child("ProfileCloseButton", true, false)
		_check(empty_close is Button, "empty overlay should have a ProfileCloseButton")
		if empty_close is Button:
			(empty_close as Button).pressed.emit()
			(empty_close as Button).pressed.emit()
			await process_frame
			await process_frame
			await process_frame
			_check(not is_instance_valid(empty_layer), "close button should free the overlay")
			_check(_closed_count == 1, "on_close should fire exactly once even if the button emits twice (got %d)" % _closed_count)
	else:
		_check(false, "overlay did not open on an empty profile")

	# --- Game 1: loss -> first_game ---------------------------------------
	var newly: Array = ProfileStore.record_game(game1, 1, "game-1")
	_check(_newly_ids(newly) == "first_game", "game 1 should unlock only first_game, got: " + _newly_ids(newly))
	if not newly.is_empty() and newly[0] is Dictionary:
		var first_entry: Dictionary = newly[0] as Dictionary
		_check(str(first_entry.get("name", "")) == "初来乍到", "unlocked achievement should carry its name")
		_check(bool(first_entry.get("unlocked", false)), "unlocked achievement entry should be marked unlocked")
		_check(not str(first_entry.get("unlocked_text", "")).is_empty(), "unlocked achievement should carry a date text")
	stats = ProfileStore.get_stats()
	_check(int(stats["games_played"]) == 1, "game 1 should count towards games_played")
	_check(int(stats["wins"]) == 0 and int(stats["losses"]) == 1, "game 1 was a loss")
	_check(int(stats["current_streak"]) == 0 and int(stats["best_streak"]) == 0, "a loss leaves streaks at 0")
	_check(int(stats["best_total"]) == 70 and int(stats["total_score"]) == 70, "best/total score after game 1")
	_check(int(stats["achievements_unlocked"]) == 1, "one achievement after game 1")
	_check(FileAccess.file_exists(_test_path), "record_game should persist the profile to the temp file")
	var recent: Array = stats["recent_games"] as Array
	_check(recent.size() == 1, "recent list should have one entry after game 1")
	if recent.size() == 1:
		var entry1: Dictionary = recent[0] as Dictionary
		for field in ["time_unix", "time_text", "player_count", "rank", "total", "mode", "won"]:
			_check(entry1.has(field), "recent entry missing field: " + field)
		_check(int(entry1.get("player_count", 0)) == 4, "recent entry should record player_count")
		_check(int(entry1.get("rank", 0)) == 2, "recent entry should record rank")
		_check(int(entry1.get("total", 0)) == 70, "recent entry should record total")
		_check(not bool(entry1.get("won", true)), "recent entry should record a loss")
		_check(str(entry1.get("mode", "")) == "标准", "base game mode should be 标准")
		_check(str(entry1.get("mode_detail", "")) == "基础规则", "base game mode detail should be 基础规则")
		_check(str(entry1.get("time_text", "")).length() == 16, "time_text should look like YYYY-MM-DD HH:MM")
		_check(int(entry1.get("time_unix", 0)) > 1000000000, "time_unix should be a real timestamp")
		_check(str(entry1.get("key", "")) == "game-1", "recent entry should remember the game_key")

	# --- Idempotency / malformed views ------------------------------------
	var duplicate: Array = ProfileStore.record_game(game1, 1, "game-1")
	_check(duplicate.is_empty(), "replaying the same game_key should unlock nothing")
	_check(int(ProfileStore.get_stats()["games_played"]) == 1, "replaying the same game_key should not double count")
	_check(ProfileStore.record_game({}, 1, "bad-empty").is_empty(), "an empty view should be ignored")
	_check(ProfileStore.record_game({"phase": "load", "you": 1}, 1, "bad-phase").is_empty(), "a non-game-over view should be ignored")
	_check(ProfileStore.record_game({"phase": "game_over", "you": 1, "game_over": {"scoreboard": []}}, 1, "bad-empty-board").is_empty(), "an empty scoreboard should be ignored")
	_check(ProfileStore.record_game(game1, 99, "bad-seat").is_empty(), "an unknown seat should be ignored")
	_check(int(ProfileStore.get_stats()["games_played"]) == 1, "ignored views must not change the stats")

	# --- Game 2: first win -------------------------------------------------
	newly = ProfileStore.record_game(game2, 1, "game-2")
	_check(_newly_ids(newly) == "first_win", "game 2 should unlock first_win, got: " + _newly_ids(newly))
	stats = ProfileStore.get_stats()
	_check(int(stats["games_played"]) == 2 and int(stats["wins"]) == 1 and int(stats["losses"]) == 1, "record after game 2")
	_check(int(stats["current_streak"]) == 1 and int(stats["best_streak"]) == 1, "first win starts a streak of 1")
	_check(int(stats["best_total"]) == 100 and int(stats["total_score"]) == 170, "scores after game 2")
	_check(str(stats["win_rate_text"]) == "50.0%", "win rate after 1 win in 2 games should be 50.0%")
	_check(int(stats["achievements_unlocked"]) == 2, "two achievements after game 2")
	_check(str((stats["recent_games"] as Array)[0]["mode_detail"]) == "基础规则", "game 2 was a base game")

	# --- Game 3: second win, still below the tycoon bar --------------------
	newly = ProfileStore.record_game(game3, 1, "game-3")
	_check(newly.is_empty(), "game 3 (streak 2, total 112) should not unlock anything yet, got: " + _newly_ids(newly))
	stats = ProfileStore.get_stats()
	_check(int(stats["wins"]) == 2 and int(stats["current_streak"]) == 2 and int(stats["best_streak"]) == 2, "streak of 2 after game 3")
	_check(int(stats["best_total"]) == 112, "best total should update to 112")
	_check(int(stats["achievements_unlocked"]) == 2, "still two achievements after game 3")

	# --- Game 4: Royal 15-card / solo / honest / lie detector / tycoon -----
	newly = ProfileStore.record_game(game4, 1, "game-4")
	_check(_newly_ids(newly) == "win_streak_3,tycoon,royal_collector,lie_detector,honest_merchant,solo_player",
		"game 4 should unlock the remaining six achievements, got: " + _newly_ids(newly))
	stats = ProfileStore.get_stats()
	_check(int(stats["games_played"]) == 4 and int(stats["wins"]) == 3 and int(stats["losses"]) == 1, "record after game 4")
	_check(int(stats["current_streak"]) == 3 and int(stats["best_streak"]) == 3, "three wins in a row after game 4")
	_check(int(stats["best_total"]) == 125 and int(stats["total_score"]) == 407, "scores after game 4")
	_check(int(stats["royal_games"]) == 1, "game 4 should be counted as a Royal game")
	_check(int(stats["achievements_unlocked"]) == 8, "all eight achievements should be unlocked after game 4")
	recent = stats["recent_games"] as Array
	_check(recent.size() == 4, "four recent entries after game 4")
	if recent.size() > 0:
		var entry4: Dictionary = recent[0] as Dictionary
		_check(str(entry4.get("mode", "")) == "皇家", "game 4 mode should be 皇家")
		_check(bool(entry4.get("won", false)), "game 4 was a win")
		_check(int(entry4.get("rank", 0)) == 1, "game 4 rank should be 1")
		_check(int(entry4.get("total", 0)) == 125, "game 4 total should be 125")
		var detail4: String = str(entry4.get("mode_detail", ""))
		for needle in ["皇家货物", "七张手牌", "随机移除 10 张", "限时 60 秒"]:
			_check(detail4.contains(needle), "Royal mode detail should mention: " + needle + " (got: " + detail4 + ")")
	var unlocked_achievements: Array = ProfileStore.get_achievements()
	_check(_unlocked_count(unlocked_achievements) == 8, "get_achievements should report 8 unlocked entries")
	var tycoon: Dictionary = ProfileStore.get_achievement("tycoon")
	_check(bool(tycoon.get("unlocked", false)) and int(tycoon.get("unlocked_at", 0)) > 0, "tycoon should carry an unlock timestamp")
	_check(str(tycoon.get("unlocked_text", "")).length() == 16, "tycoon should carry an unlock date text")
	_check(ProfileStore.get_achievement("not-a-real-achievement").is_empty(), "unknown achievement lookup should return {}")
	_check(ProfileStore.record_game(game4, 1, "game-4").is_empty(), "replaying game 4 should be a no-op")
	_check(int(ProfileStore.get_stats()["games_played"]) == 4, "replaying game 4 should not double count")

	# --- Streak reset + recent-10 cap --------------------------------------
	newly = ProfileStore.record_game(_loss_game(40), 1, "game-5")
	_check(newly.is_empty(), "a loss cannot unlock anything new")
	stats = ProfileStore.get_stats()
	_check(int(stats["current_streak"]) == 0, "a loss should reset the current streak")
	_check(int(stats["best_streak"]) == 3, "the best streak should be kept after a loss")
	_check(int(stats["best_total"]) == 125, "the best total should be kept after a loss")
	_check(int(stats["games_played"]) == 5 and int(stats["wins"]) == 3, "record after game 5")
	for number in range(6, 14):
		var loss_new: Array = ProfileStore.record_game(_loss_game(30 + number), 1, "game-%d" % number)
		_check(loss_new.is_empty(), "loss game %d should unlock nothing" % number)
	stats = ProfileStore.get_stats()
	_check(int(stats["games_played"]) == 13, "13 games should be recorded")
	_check(int(stats["wins"]) == 3 and int(stats["losses"]) == 10, "3 wins / 10 losses after 13 games")
	_check(int(stats["current_streak"]) == 0 and int(stats["best_streak"]) == 3, "streaks after the losing run")
	_check(int(stats["best_total"]) == 125, "best total should still be 125")
	recent = stats["recent_games"] as Array
	_check(recent.size() == 10, "recent list should be capped at 10 entries")
	if recent.size() == 10:
		_check(str(recent[0].get("key", "")) == "game-13", "newest recent entry should be game-13")
		_check(str(recent[9].get("key", "")) == "game-4", "oldest kept recent entry should be game-4")
		var recent_keys: Array = []
		for entry_value in recent:
			recent_keys.append(str((entry_value as Dictionary).get("key", "")))
		for dropped in ["game-1", "game-2", "game-3"]:
			_check(not recent_keys.has(dropped), "recent list should have dropped: " + dropped)

	# --- Persistence: reload from disk -------------------------------------
	ProfileStore.reload_from_disk()
	var reloaded: Dictionary = ProfileStore.get_stats()
	_check(int(reloaded["games_played"]) == 13 and int(reloaded["wins"]) == 3, "stats should reload from disk")
	_check(int(reloaded["best_streak"]) == 3 and int(reloaded["best_total"]) == 125, "streaks/best total should reload from disk")
	_check((reloaded["recent_games"] as Array).size() == 10, "recent list should reload from disk")
	if (reloaded["recent_games"] as Array).size() > 0:
		_check(str((reloaded["recent_games"] as Array)[0].get("key", "")) == "game-13", "recent order should survive a reload")
	_check(_unlocked_count(ProfileStore.get_achievements()) == 8, "achievements should reload from disk")
	_check(bool(ProfileStore.get_achievement("tycoon").get("unlocked", false)), "tycoon should still be unlocked after reload")
	_check(int(reloaded["royal_games"]) == 1, "royal games counter should reload")
	ProfileStore.set_data_path(_test_path)
	_check(int(ProfileStore.get_stats()["games_played"]) == 13, "a fresh cache load should see the same stats")
	_check(ProfileStore.record_game(game4, 1, "game-4").is_empty(), "seen keys should survive a reload")
	_check(int(ProfileStore.get_stats()["games_played"]) == 13, "dedupe after reload should not double count")

	# --- get_stats returns copies ------------------------------------------
	var snapshot: Dictionary = ProfileStore.get_stats()
	snapshot["games_played"] = 999
	if (snapshot["recent_games"] as Array).size() > 0:
		(snapshot["recent_games"] as Array)[0]["total"] = -5
	_check(int(ProfileStore.get_stats()["games_played"]) == 13, "mutating a get_stats snapshot must not change the store")
	if (ProfileStore.get_stats()["recent_games"] as Array).size() > 0:
		_check(int((ProfileStore.get_stats()["recent_games"] as Array)[0]["total"]) != -5, "mutating a recent entry snapshot must not change the store")

	# --- reset_stats -------------------------------------------------------
	ProfileStore.reset_stats()
	stats = ProfileStore.get_stats()
	_check(int(stats["games_played"]) == 0 and int(stats["wins"]) == 0, "reset_stats should clear games/wins")
	_check(int(stats["best_streak"]) == 0 and int(stats["best_total"]) == 0 and int(stats["total_score"]) == 0, "reset_stats should clear records")
	_check((stats["recent_games"] as Array).is_empty(), "reset_stats should clear the recent list")
	_check(int(stats["achievements_unlocked"]) == 0, "reset_stats should clear achievements")
	_check(_unlocked_count(ProfileStore.get_achievements()) == 0, "get_achievements should show all locked after reset")
	var after_reset: Array = ProfileStore.record_game(game1, 1, "game-1")
	_check(_newly_ids(after_reset) == "first_game", "seen keys should be cleared by reset_stats so a key can be reused")
	_check(int(ProfileStore.get_stats()["games_played"]) == 1, "recording after a reset should start from 1 again")
	ProfileStore.reset_stats()

	# --- Edge cases: fallback seat/key, sparse view, no options/log --------
	_check(ProfileStore.record_game({}, 0, "invalid").is_empty(), "empty view is still ignored after reset")
	var sparse: Dictionary = game1.duplicate(true)
	sparse.erase("options")
	sparse.erase("log")
	sparse.erase("bots")
	sparse.erase("players")
	sparse["you"] = 1
	var fallback_new: Array = ProfileStore.record_game(sparse, -1, "")
	_check(_newly_ids(fallback_new) == "first_game", "my_index=-1 and an empty game_key should fall back safely, got: " + _newly_ids(fallback_new))
	stats = ProfileStore.get_stats()
	_check(int(stats["games_played"]) == 1, "the fallback view should be recorded once")
	_check(str((stats["recent_games"] as Array)[0].get("mode", "")) == "标准", "missing options should default to 标准")
	_check(str((stats["recent_games"] as Array)[0].get("mode_detail", "")) == "基础规则", "missing options should default to 基础规则")
	_check(ProfileStore.record_game(sparse, -1, "").is_empty(), "the derived fallback key should be idempotent for the same view")
	_check(int(ProfileStore.get_stats()["games_played"]) == 1, "the repeated fallback view must not double count")
	var switched: Dictionary = game1.duplicate(true)
	switched["you"] = 0
	var switched_new: Array = ProfileStore.record_game(switched, -1, "seat-0-win")
	_check(_newly_ids(switched_new) == "first_win", "view.you should be used as the seat when my_index is -1, got: " + _newly_ids(switched_new))
	_check(int(ProfileStore.get_stats()["wins"]) == 1, "seat 0 should be recorded as the winner")
	ProfileStore.reset_stats()

	# --- v1.2 quick_game option should show up in the mode detail ---------
	var quick_view: Dictionary = game2.duplicate(true)
	quick_view["options"] = {"use_royal_goods": false, "hand_size": 6, "remove_random": 0, "quick_game": true}
	var quick_new: Array = ProfileStore.record_game(quick_view, 1, "quick-1")
	_check(_newly_ids(quick_new) == "first_game,first_win", "quick-game view should still derive achievements, got: " + _newly_ids(quick_new))
	var quick_recent: Array = ProfileStore.get_stats()["recent_games"] as Array
	_check(quick_recent.size() == 1 and str((quick_recent[0] as Dictionary).get("mode_detail", "")).contains("快速局"),
		"quick_game option should appear in the recent mode detail")
	ProfileStore.reset_stats()

	# --- Overlay with real data --------------------------------------------
	ProfileStore.record_game(game1, 1, "seed-1")
	ProfileStore.record_game(game2, 1, "seed-2")
	_closed_count = 0
	var full_value: Variant = ProfileOverlay.show_overlay(host, Callable(self, "_on_overlay_closed"))
	_check(full_value is Control, "profile overlay should open with data")
	if full_value is Control:
		var full_layer: Control = full_value as Control
		await process_frame
		await process_frame
		_check(full_layer.name == "ProfileOverlay", "overlay node should be named ProfileOverlay")
		_check(host.has_node("ProfileOverlay"), "overlay should be parented to the host")
		_check(ProfileOverlay.show_overlay(host, Callable(self, "_on_overlay_closed")) == full_layer, "re-opening while visible should reuse the layer")
		_check(host.get_node_or_null("ProfileOverlay") == full_layer, "duplicate overlay should not be added")
		var scroll_node: Node = full_layer.find_child("ProfileScroll", true, false)
		_check(scroll_node is ScrollContainer, "profile content should live in a ScrollContainer")
		if scroll_node is ScrollContainer:
			_check((scroll_node as ScrollContainer).horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED, "profile scroll should only scroll vertically")
			_check((scroll_node as ScrollContainer).get_child_count() > 0, "profile scroll should have content")
		var full_text: String = _collect_text(full_layer)
		for needle in ["我的战绩", "总对局", "胜场", "胜率", "当前连胜", "最佳连胜", "最高总分", "最近对局", "成就墙", "50.0%"]:
			_check(full_text.contains(needle), "profile overlay should display: " + needle)
		_check(full_text.contains("已解锁 2 / 8"), "profile overlay should show 2 / 8 unlocked")
		_check(full_text.contains("初来乍到") and full_text.contains("三连胜"), "profile overlay should list unlocked and locked achievement names")
		_check(full_text.contains("已解锁") and full_text.contains("未解锁"), "profile overlay should distinguish unlocked / locked achievements")
		_check(full_text.contains("第 1 名") and full_text.contains("第 2 名"), "profile overlay should show the recorded ranks")
		_check(full_text.contains("胜") and full_text.contains("负"), "profile overlay should show win/loss results")
		_check(not full_text.contains("还没有对局记录"), "seeded profile should not show the empty recent message")
		_press_escape()
		await process_frame
		await process_frame
		await process_frame
		_check(not is_instance_valid(full_layer), "Esc should free the profile overlay")
		_check(host.get_node_or_null("ProfileOverlay") == null, "Esc should remove the overlay from the host")
		_check(_closed_count == 1, "Esc should call on_close exactly once (got %d)" % _closed_count)
	else:
		_check(false, "profile overlay did not open with data")

	# Reopen and close with the 关闭 button.
	var button_value: Variant = ProfileOverlay.show_overlay(host, Callable(self, "_on_overlay_closed"))
	if button_value is Control:
		var button_layer: Control = button_value as Control
		await process_frame
		await process_frame
		var close_button: Node = button_layer.find_child("ProfileCloseButton", true, false)
		_check(close_button is Button, "profile overlay should have a ProfileCloseButton")
		if close_button is Button:
			(close_button as Button).pressed.emit()
			await process_frame
			await process_frame
			await process_frame
			_check(not is_instance_valid(button_layer), "关闭 button should free the profile overlay")
			_check(host.get_node_or_null("ProfileOverlay") == null, "关闭 button should remove the overlay from the host")
			_check(_closed_count == 2, "关闭 button should call on_close exactly once (got %d)" % _closed_count)
	else:
		_check(false, "profile overlay did not reopen for the close-button check")

	# --- Cleanup: delete the temp profile file -----------------------------
	_remove_file(_test_path)
	ProfileStore.set_data_path(ProfileStore.DATA_PATH)
	_check(not FileAccess.file_exists(_test_path), "temp profile file should be cleaned up")
	host.queue_free()
	await process_frame
	await process_frame
	await process_frame

	if _failures.is_empty():
		print("PROFILE_TEST_OK checks=%d stats+achievements+overlay" % _passes)
		quit(0)
	else:
		print("PROFILE_TEST_FAILED count=%d" % _failures.size())
		for failure in _failures:
			print("  - ", failure)
		quit(1)
