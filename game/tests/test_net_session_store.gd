extends SceneTree
## v1.2 Net session persistence test (single process, no real peers):
##  * client session file public API (save/read/discard/corrupt/game-over cleanup)
##  * host auto-save fields, action log with host + AI actions
##  * restore_saved_host_session(): replay equivalence (view/log/round vs raw core)
##  * solo + bots resume keeps running; game over / leave clears the save
##  * damaged saves fail safely; client cold-resume timeout clears the save
## Run:
##   godot --headless --path game --script res://tests/test_net_session_store.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24641
const UNUSED_PORT := 24649
const HOST_FILE := "user://host_session.json"
const CLIENT_FILE := "user://client_session.json"
const COMPARE_KEYS := [
	"phase", "round", "total_rounds", "sheriff", "player_count", "you", "deck_count",
	"market", "declaration", "inspection", "pending", "players", "log", "discard_piles",
	"options", "game_over",
]

var net
var failures: Array = []
var action_errors: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error("net_session_store: " + message)


func _on_action_error(message: String) -> void:
	action_errors.append(message)


func _wait_until(predicate: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if predicate.call():
			return true
	return false


func _read_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text := file.get_as_text()
	file.close()
	return text


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _cleanup_files() -> void:
	for path in [HOST_FILE, CLIENT_FILE, HOST_FILE + ".tmp", CLIENT_FILE + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _same_state(a: Dictionary, b: Dictionary) -> bool:
	for key in COMPARE_KEYS:
		if JSON.stringify(a.get(key)) != JSON.stringify(b.get(key)):
			return false
	return true


func _first_difference(a: Dictionary, b: Dictionary) -> String:
	for key in COMPARE_KEYS:
		if JSON.stringify(a.get(key)) != JSON.stringify(b.get(key)):
			return key
	return ""


func _replay_core(saved: Dictionary) -> Dictionary:
	# Independent reconstruction: a fresh NDHGameCore + saved config + logged
	# actions. Its view must match both the live pre-crash core and the restored one.
	var core = ClassDB.instantiate("NDHGameCore")
	if core == null:
		return {"error": "NDHGameCore unavailable"}
	var players: Array = []
	for entry in saved.get("lobby_players", []):
		players.append(str(entry.get("name", "玩家")))
	var options: Dictionary = saved.get("game_options", {})
	var config := {
		"players": players,
		"use_royal_goods": bool(options.get("use_royal_goods", false)),
		"hand_size": int(options.get("hand_size", 6)),
		"remove_random": int(options.get("remove_random", 0)),
		"quick_game": bool(options.get("quick_game", false)),
		"seed": int(saved.get("seed", 0)),
		"starting_sheriff": int(saved.get("starting_sheriff", 0)),
	}
	var started: Dictionary = net._parse_json(core.start_game(JSON.stringify(config)))
	if not started.get("ok", false):
		return {"error": "start: " + str(started.get("error", ""))}
	var actions: Array = saved.get("actions", [])
	for index in range(actions.size()):
		var record: Dictionary = actions[index]
		var result: Dictionary = net._parse_json(core.apply_action(int(record.get("player", -1)), JSON.stringify(record.get("action", {}))))
		if not result.get("ok", false):
			return {"error": "step %d: %s" % [index + 1, str(result.get("error", ""))]}
	return net._parse_json(core.get_view(0))


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.action_error.connect(_on_action_error)
	_cleanup_files()
	net.ai_step_delay_ms = 20
	net.bot_sheriff_offer_grace_ms = 60
	net.timeout_retry_ms = 150
	net.host_reconnect_grace_ms = 3000
	net.reconnect_initial_delay_ms = 40
	net.reconnect_retry_ms = 100

	# --- 1. Empty state: no save files, no accidental network session. -------
	_check(not net.has_saved_host_session(), "empty: host save should not exist")
	_check(net.get_saved_host_summary().is_empty(), "empty: host summary should be {}")
	_check(not net.has_saved_client_session(), "empty: client save should not exist")
	_check(net.get_saved_client_session().is_empty(), "empty: client session should be {}")
	var empty_restore: String = net.restore_saved_host_session()
	_check(not empty_restore.is_empty(), "empty: restore should return an error")
	_check(not net.is_host and not net.is_client and not net.game_active, "empty: restore must not open a session")
	var empty_resume: String = net.resume_saved_client_session()
	_check(not empty_resume.is_empty(), "empty: resume should return an error")
	_check(not net.is_client and not net.is_reconnecting(), "empty: failed resume must not connect")

	# --- 2. Client session file public API --------------------------------
	net.is_client = true
	net.host_ip = "127.0.0.1"
	net.port = TEST_PORT
	net.my_name = "冷启动者"
	net._client_token = "0123456789abcdef0123456789abcdef"
	net.game_active = true
	net._save_client_session()
	net.is_client = false
	net.game_active = false
	_check(net.has_saved_client_session(), "client: valid save should be detected")
	var loaded: Dictionary = net.get_saved_client_session()
	_check(str(loaded.get("host_ip", "")) == "127.0.0.1", "client: host_ip round trip")
	_check(int(loaded.get("port", 0)) == TEST_PORT, "client: port round trip")
	_check(str(loaded.get("name", "")) == "冷启动者", "client: name round trip")
	_check(str(loaded.get("token", "")) == "0123456789abcdef0123456789abcdef", "client: token round trip")
	_check(int(loaded.get("timestamp", 0)) > 0, "client: timestamp recorded")
	var raw_client: Dictionary = net._parse_json(_read_text(CLIENT_FILE))
	_check(int(raw_client.get("version", 0)) == 1, "client: version field written")
	_check(not raw_client.has("password"), "client: save must not contain a room password")
	# A game-over view clears the client save automatically.
	net.is_client = true
	net._client_view({"phase": "game_over", "you": 0, "log": []})
	net.is_client = false
	_check(not net.has_saved_client_session(), "client: game_over view clears saved session")
	_check(not FileAccess.file_exists(CLIENT_FILE), "client: game_over removes the file")
	# Manual discard + corrupt file handling.
	net.is_client = true
	net.game_active = true
	net._save_client_session()
	net.is_client = false
	net.game_active = false
	net.discard_saved_client_session()
	_check(not net.has_saved_client_session(), "client: discard removes the save")
	_write_text(CLIENT_FILE, "{broken json")
	_check(not net.has_saved_client_session(), "client: corrupt file is ignored")
	_check(net.get_saved_client_session().is_empty(), "client: corrupt file returns {}")
	var corrupt_resume: String = net.resume_saved_client_session()
	_check(not corrupt_resume.is_empty(), "client: corrupt save cannot resume")
	_check(not FileAccess.file_exists(CLIENT_FILE), "client: corrupt save is discarded by resume")

	# --- 3. Host lobby: password, ready flags, 6 bot difficulties, quick_game --
	var host_error: String = net.host_game("StoreHost", TEST_PORT, "room-secret")
	_check(host_error.is_empty(), "host: create room: " + host_error)
	_check(net.is_host, "host: is_host set")
	_check(net.has_room_password(), "host: password flag set")
	_check(bool(net.lobby_players[0].get("ready", false)), "host: host seat auto-ready")
	_check(net.all_humans_ready(), "host: host-only room is all ready")
	_check(net.BOT_DIFFICULTY_NAMES.size() == 6, "host: six bot difficulty names")
	_check(str(net.BOT_DIFFICULTY_NAMES[5]) == "老好人", "host: sixth difficulty label")
	_check(net.add_bot(5).is_empty(), "host: add difficulty-5 bot")
	_check(net.add_bot(3).is_empty(), "host: add difficulty-3 bot")
	_check(int(net.lobby_players[1].get("bot_difficulty", -1)) == 5, "host: bot difficulty 5 kept")
	_check(int(net.lobby_players[2].get("bot_difficulty", -1)) == 3, "host: bot difficulty 3 kept")
	_check(bool(net.lobby_players[1].get("ready", false)) and bool(net.lobby_players[2].get("ready", false)), "host: bots auto-ready")
	_check(net.all_humans_ready(), "host: host + bots are all ready")
	_check(not net.set_ready(false).is_empty(), "host: host cannot unready")
	_check(net.set_ready(true).is_empty(), "host: set_ready(true) is a harmless no-op")
	_check(not net.kick_player(0).is_empty(), "host: cannot kick self")
	_check(not net.kick_player(1).is_empty(), "host: bots are not kickable via kick_player")
	_check(not net.kick_player(99).is_empty(), "host: invalid kick index rejected")
	for pair in [
		["use_royal_goods", true], ["hand_size", 7], ["remove_random", 10],
		["quick_game", true], ["turn_timeout", 0],
	]:
		var option_error: String = net.set_game_option(str(pair[0]), pair[1])
		_check(option_error.is_empty(), "host: set option %s: %s" % [str(pair[0]), option_error])
	_check(bool(net.game_options.get("quick_game", false)), "host: quick_game option stored")
	# A human seat that has not readied blocks start_game with a clear message.
	net.lobby_players.append({"peer_id": 99, "name": "未准备者", "is_bot": false, "ready": false})
	_check(not net.all_humans_ready(), "ready: unready human blocks all_humans_ready")
	var not_ready_error: String = net.start_game()
	_check(not_ready_error.contains("未准备") and not_ready_error.contains("未准备者"), "ready: clear start error, got: " + not_ready_error)
	_check(not net.game_active and not net.has_saved_host_session(), "ready: rejected start must not create a save")
	net.lobby_players.remove_at(net.lobby_players.size() - 1)
	_check(net.all_humans_ready(), "ready: removing the unready human restores ready state")

	# --- 4. Match start: explicit seed/sheriff, save written immediately -----
	var start_error: String = net.start_game()
	_check(start_error.is_empty(), "start: host + bots should start: " + start_error)
	_check(not net.local_view.is_empty(), "start: initial view present synchronously")
	var raw_start: Dictionary = net._parse_json(_read_text(HOST_FILE))
	_check(int(raw_start.get("version", 0)) == 1, "save: version field")
	_check(raw_start.has("seed") and raw_start.has("starting_sheriff"), "save: seed and starting_sheriff written")
	_check(int(raw_start.get("starting_sheriff", -1)) == int(net.local_view.get("sheriff", -2)), "save: starting sheriff is the actual first sheriff")
	_check((raw_start.get("actions", []) as Array).is_empty(), "save: no actions at start")
	_check(str(raw_start.get("host_name", "")) == "StoreHost", "save: host_name")
	_check(int(raw_start.get("port", 0)) == TEST_PORT, "save: port")
	_check(not _read_text(HOST_FILE).contains("room-secret"), "save: room password never written to disk")
	var start_summary: Dictionary = net.get_saved_host_summary()
	_check(str(start_summary.get("host_name", "")) == "StoreHost", "summary: host_name")
	_check(int(start_summary.get("player_count", 0)) == 3, "summary: player_count")
	_check(int(start_summary.get("human_count", 0)) == 1, "summary: human_count")
	_check(int(start_summary.get("bot_count", 0)) == 2, "summary: bot_count")
	_check(int(start_summary.get("round", 0)) == 1, "summary: round 1")
	_check(str(start_summary.get("phase", "")) == "market", "summary: initial phase market")
	_check(int(start_summary.get("action_count", -1)) == 0, "summary: action_count 0")
	_check(bool(start_summary.get("game_options", {}).get("quick_game", false)), "summary: quick_game option")
	var summary_players: Array = start_summary.get("players", [])
	_check(summary_players.size() == 3, "summary: three players")
	if summary_players.size() == 3:
		_check(str(summary_players[1].get("name", "")) == str(raw_start["lobby_players"][1].get("name", "")), "summary: bot name")
		_check(int(summary_players[1].get("bot_difficulty", -1)) == 5, "summary: bot difficulty")
		_check(bool(summary_players[1].get("is_bot", false)), "summary: bot flag")
		_check(bool(summary_players[2].get("ready", false)), "summary: bot ready")
	var start_tokens: Dictionary = raw_start.get("match_tokens", {})
	_check(start_tokens.has("0") and not str(start_tokens.get("0", "")).is_empty(), "save: host seat token")
	_check(not start_tokens.has("1") and not start_tokens.has("2"), "save: bots have no tokens")

	# --- 5. Drive host + AI to a mid-game state, then snapshot -----------------
	var drive_deadline := Time.get_ticks_msec() + 20000
	var reached := false
	while Time.get_ticks_msec() < drive_deadline:
		await create_timer(0.02).timeout
		if net.local_view.is_empty():
			continue
		var log_size: int = (net.local_view.get("log", []) as Array).size()
		if log_size >= 24 and int(net.local_view.get("round", 0)) >= 2:
			reached = true
			break
		var action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
	_check(reached, "drive: host + AI reached round 2 with enough log entries")
	_check(not (net.local_view.get("phase", "") == "game_over"), "drive: snapshot taken before game over")
	var saved_text_before := _read_text(HOST_FILE)
	var saved_before: Dictionary = net._parse_json(saved_text_before)
	var before_view: Dictionary = net.local_view.duplicate(true)
	var before_raw: Dictionary = net._parse_json(net._match_core.get_view(0))
	var actions_before: Array = saved_before.get("actions", [])
	var host_action_count := 0
	var ai_action_count := 0
	for raw_record in actions_before:
		if int(raw_record.get("player", -1)) == 0:
			host_action_count += 1
		else:
			ai_action_count += 1
	_check(host_action_count > 0, "save: host actions were recorded")
	_check(ai_action_count > 0, "save: AI actions were recorded")
	_check(actions_before.size() == net._action_log.size(), "save: saved action count equals in-memory log")
	_check(int(saved_before.get("round", 0)) == int(before_view.get("round", -1)), "save: saved round matches view")
	_check(str(saved_before.get("phase", "")) == str(before_view.get("phase", "")), "save: saved phase matches view")
	_check(int(saved_before.get("seed", -1)) == net._match_seed, "save: seed matches match seed")
	_check(int(saved_before.get("starting_sheriff", -1)) == net._match_starting_sheriff, "save: starting sheriff matches")
	_check(int(saved_before.get("updated_at", 0)) > 0, "save: updated_at present")
	var saved_players: Array = saved_before.get("lobby_players", [])
	_check(saved_players.size() == 3, "save: lobby_players count")
	if saved_players.size() == 3:
		_check(str(saved_players[0].get("name", "")) == "StoreHost" and not bool(saved_players[0].get("is_bot", true)), "save: host entry")
		_check(bool(saved_players[1].get("is_bot", false)) and int(saved_players[1].get("bot_difficulty", -1)) == 5, "save: bot 1 entry")
		_check(int(saved_players[2].get("bot_difficulty", -1)) == 3, "save: bot 2 entry")
	_check(bool(saved_before.get("game_options", {}).get("quick_game", false)), "save: quick_game in game_options")

	# --- 6. Independent raw-core replay equals the live core ---------------
	var replay_view: Dictionary = _replay_core(saved_before)
	_check(not replay_view.has("error"), "replay: raw core replay succeeds: " + str(replay_view.get("error", "")))
	_check(JSON.stringify(replay_view) == JSON.stringify(before_raw), "replay: raw replay view exactly equals live core view")
	_check(_same_state(replay_view, before_view), "replay: raw replay matches live view fields")

	# --- 7. Simulate a crash: leave clears, restore snapshot file, restore ---
	net.leave_session()
	await _wait_until(func() -> bool: return not net.is_host, 2000)
	_check(not net.is_host and not net.game_active, "leave: host session reset")
	_check(not net.has_saved_host_session() and not FileAccess.file_exists(HOST_FILE), "leave: active leave clears the host save")
	_write_text(HOST_FILE, saved_text_before)
	_check(net.has_saved_host_session(), "restore: crash snapshot is offered")
	var restore_error: String = net.restore_saved_host_session()
	_check(restore_error.is_empty(), "restore: succeeds: " + restore_error)
	_check(net.is_host and net.game_active and not net.is_client, "restore: host session active")
	_check(not net.local_view.is_empty(), "restore: local_view populated immediately")
	_check(net.lobby_players.size() == 3, "restore: lobby_players restored")
	if net.lobby_players.size() == 3:
		_check(str(net.lobby_players[0].get("name", "")) == "StoreHost", "restore: host name")
		_check(bool(net.lobby_players[0].get("ready", false)), "restore: host ready")
		_check(bool(net.lobby_players[1].get("is_bot", false)) and int(net.lobby_players[1].get("bot_difficulty", -1)) == 5, "restore: bot 1 restored")
		_check(int(net.lobby_players[2].get("bot_difficulty", -1)) == 3, "restore: bot 2 restored")
		_check(bool(net.lobby_players[1].get("ready", false)) and bool(net.lobby_players[2].get("ready", false)), "restore: bots ready")
		_check(int(net.lobby_players[1].get("peer_id", -1)) == 0, "restore: bot peer id reset")
	_check(bool(net.game_options.get("quick_game", false)), "restore: quick_game option restored")
	_check(bool(net.game_options.get("use_royal_goods", false)), "restore: royal option restored")
	_check(int(net.game_options.get("hand_size", 0)) == 7, "restore: hand_size restored")
	_check(int(net.game_options.get("remove_random", -1)) == 10, "restore: remove_random restored")
	_check(not net.has_room_password(), "restore: password is intentionally not persisted")
	_check(int(net._match_seed) == int(saved_before.get("seed", -2)), "restore: seed restored")
	_check(int(net._match_starting_sheriff) == int(saved_before.get("starting_sheriff", -2)), "restore: starting sheriff restored")
	_check(str(net._match_tokens.get(0, "")) == str(start_tokens.get("0", "")), "restore: host token restored")
	_check(net._match_tokens.size() == 1, "restore: only human seats have tokens")
	_check(net._disconnected_indices.is_empty(), "restore: solo + bots has no disconnected humans")
	_check(not net.is_game_paused(), "restore: solo + bots resumes unpaused")
	var restored_view: Dictionary = net.local_view.duplicate(true)
	_check(_same_state(before_view, restored_view), "restore: view matches pre-crash view (diff: %s)" % _first_difference(before_view, restored_view))
	_check(JSON.stringify(before_view.get("log")) == JSON.stringify(restored_view.get("log")), "restore: log identical")
	_check(int(restored_view.get("round", 0)) == int(before_view.get("round", -1)), "restore: round identical")
	_check(str(restored_view.get("phase", "")) == str(before_view.get("phase", "")), "restore: phase identical")
	var restored_raw: Dictionary = net._parse_json(net._match_core.get_view(0))
	_check(JSON.stringify(restored_raw) == JSON.stringify(before_raw), "restore: restored core view exactly equals pre-crash core view")
	_check(JSON.stringify(replay_view) == JSON.stringify(restored_raw), "restore: independent replay equals restored core view")
	_check((net._action_log.size() as int) == actions_before.size(), "restore: in-memory action log restored")

	# Solo + bots: AI/timer resume without waiting for any human.
	var log_before_continue: int = (net.local_view.get("log", []) as Array).size()
	var continued: bool = await _wait_until(func() -> bool: return (net.local_view.get("log", []) as Array).size() > log_before_continue, 3000)
	_check(continued, "restore: solo + bot game continues to run AI after restore")

	# --- 8. Play the restored match to game over; save must be cleared ------
	net.ai_step_delay_ms = 15
	var over_deadline := Time.get_ticks_msec() + 35000
	var saw_game_over := false
	while Time.get_ticks_msec() < over_deadline:
		await create_timer(0.02).timeout
		if net.local_view.is_empty():
			continue
		if str(net.local_view.get("phase", "")) == "game_over":
			saw_game_over = true
			break
		var play_action: Dictionary = BotLogic.next_action(net.local_view, int(net.my_index))
		if not play_action.is_empty():
			net.submit_action(play_action)
	_check(saw_game_over, "game_over: restored game reaches game_over")
	_check(action_errors.is_empty(), "game_over: no action errors while playing (errors=%s)" % str(action_errors))
	_check(not net.has_saved_host_session(), "game_over: saved host session cleared")
	_check(not FileAccess.file_exists(HOST_FILE), "game_over: host save file removed")
	_check(net._action_log.is_empty(), "game_over: in-memory action log cleared")
	# A fresh match after game over writes a new, empty save.
	var restart_error: String = net.restart_game()
	_check(restart_error.is_empty(), "restart: after game over succeeds: " + restart_error)
	_check(net.game_active and not net.local_view.is_empty(), "restart: new match active")
	_check(net.has_saved_host_session(), "restart: new save written")
	var restarted_raw: Dictionary = net._parse_json(_read_text(HOST_FILE))
	_check((restarted_raw.get("actions", []) as Array).is_empty(), "restart: new save has empty action log")
	_check(int(restarted_raw.get("round", 0)) == 1, "restart: new save starts at round 1")
	net.leave_session()
	await _wait_until(func() -> bool: return not net.is_host, 2000)
	_check(not net.is_host and not net.has_saved_host_session(), "leave: leaving the restarted match clears the save")

	# --- 9. Damaged saves fail safely ---------------------------------------
	_write_text(HOST_FILE, "{broken json")
	_check(not net.has_saved_host_session(), "damaged: non-JSON save is ignored")
	_check(net.get_saved_host_summary().is_empty(), "damaged: summary is {}")
	var broken_error: String = net.restore_saved_host_session()
	_check(not broken_error.is_empty(), "damaged: restore returns an error")
	_check(not net.is_host and not net.is_client and not net.game_active, "damaged: no session left behind")
	var tampered: Dictionary = net._parse_json(saved_text_before)
	tampered["actions"] = [{"player": 0, "action": {"type": "hack_the_bank"}}]
	_write_text(HOST_FILE, JSON.stringify(tampered))
	_check(net.has_saved_host_session(), "tampered: structurally valid save is still offered")
	var tampered_error: String = net.restore_saved_host_session()
	_check(not tampered_error.is_empty() and tampered_error.contains("重放"), "tampered: replay failure reported, got: " + tampered_error)
	_check(not net.is_host and not net.is_client and not net.game_active, "tampered: failed replay leaves no session")
	_check(not net.is_game_paused(), "tampered: failed replay leaves no paused state")
	_check(FileAccess.file_exists(HOST_FILE), "tampered: failed replay keeps the save for inspection")
	var reuse_error: String = net.host_game("StoreHost", TEST_PORT, "again")
	_check(reuse_error.is_empty(), "tampered: port is free again after a failed restore: " + reuse_error)
	net.leave_session()
	await _wait_until(func() -> bool: return not net.is_host, 2000)
	_cleanup_files()

	# --- 10. Client cold resume: timeout clears the save and resets state ----
	var resume_events: Array = []
	var join_failures: Array = []
	net.resume_failed.connect(func(message: String) -> void: resume_events.append(message))
	net.resume_state_changed.connect(func(resuming: bool, message: String) -> void: resume_events.append([resuming, message]))
	net.join_failed.connect(func(message: String) -> void: join_failures.append(message))
	net.client_reconnect_timeout_ms = 700
	net.reconnect_initial_delay_ms = 60
	net.reconnect_retry_ms = 120
	_write_text(CLIENT_FILE, JSON.stringify({
		"version": 1,
		"host_ip": "127.0.0.1",
		"port": UNUSED_PORT,
		"name": "冷启动者",
		"token": "0123456789abcdef0123456789abcdef",
		"timestamp": 1234567890,
	}))
	_check(net.has_saved_client_session(), "resume: handcrafted save is readable")
	var resume_error: String = net.resume_saved_client_session()
	_check(resume_error.is_empty(), "resume: starts without error: " + resume_error)
	_check(net.is_client and net.is_reconnecting(), "resume: entering reconnecting state")
	var resume_finished: bool = await _wait_until(func() -> bool: return not net.is_client and not net.is_reconnecting(), 5000)
	_check(resume_finished, "resume: timeout/failure returns to idle state")
	_check(not net.has_saved_client_session() and not FileAccess.file_exists(CLIENT_FILE), "resume: failed cold resume clears the save")
	_check(not join_failures.is_empty(), "resume: join_failed emitted for MainMenu")
	_check(not resume_events.is_empty(), "resume: resume_failed/resume_state_changed emitted")
	_check(not net._cold_resume and not net._pending_resume_start, "resume: cold resume flags reset")
	var resume_again: String = net.resume_saved_client_session()
	_check(not resume_again.is_empty(), "resume: no save is offered after failure")

	_cleanup_files()
	var ok := failures.is_empty()
	print("NET_SESSION_STORE_", "OK" if ok else "FAILED", " failures=", failures.size(),
		" actions=", actions_before.size(), " round=", before_view.get("round", 0),
		" phase=", before_view.get("phase", ""))
	for failure in failures:
		print("  - ", failure)
	quit(0 if ok else 1)
