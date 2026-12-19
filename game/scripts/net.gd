extends Node
## LAN session, lobby, host-authoritative game sync, AI seats, reconnection,
## host pause and per-action timeout.
##
## The host owns the only NDHGameCore instance. Clients receive only their own
## filtered view and send action requests. Bots run locally on the host through
## BotBrain using the same filtered views a human would receive.

signal lobby_updated
signal joined_lobby
signal join_failed(message: String)
signal game_started
signal view_updated(view: Dictionary)
signal action_error(message: String)
signal reconnect_state_changed(reconnecting: bool, message: String)

const DEFAULT_PORT := 24567
const MIN_PLAYERS := 3
const MAX_PLAYERS := 5
const BOT_NAMES := ["电脑·罗宾", "电脑·玛丽安", "电脑·图克修士", "电脑·小约翰", "电脑·艾伦"]
const BOT_DIFFICULTY_NAMES := ["简单", "普通", "困难"]
const DEFAULT_GAME_OPTIONS := {
	"use_royal_goods": false,
	"hand_size": 6,
	"remove_random": 0,
	"turn_timeout": 0,
}
var ai_step_delay_ms := 700
var bot_sheriff_offer_grace_ms := 8000
var host_reconnect_grace_ms := 60000
var client_reconnect_timeout_ms := 45000
var reconnect_retry_ms := 1500
var reconnect_initial_delay_ms := 250
var timeout_retry_ms := 1200

var is_host := false
var is_client := false
var game_active := false
var lobby_players: Array = []
var my_index := -1
var my_name := "玩家"
var host_ip := ""
var port := DEFAULT_PORT
var local_view: Dictionary = {}
var pending_message := ""
var game_options: Dictionary = DEFAULT_GAME_OPTIONS.duplicate(true)
var host_paused := false

var _client_joined := false
var _match_core = null
var _scene_change_pending := false

# Per-match bookkeeping.
var _match_tokens: Dictionary = {}       # seat index -> reconnect token (humans only)
var _join_tokens: Dictionary = {}        # peer id -> reconnect token while in lobby
var _disconnected_indices: Array = []
var _host_grace_deadline_ms := 0
var _manual_pause := false
var _turn_deadline_ms := 0
var _timeout_remaining_ms := 0
var _ai_next_at_ms := 0
var _bot_brains: Dictionary = {}         # player index -> BotBrain
var _catalog_types_cache: Array = []

# Client-side reconnection.
var _client_token := ""
var _reconnecting := false
var _reconnect_message := ""
var _reconnect_deadline_ms := 0
var _reconnect_next_attempt_ms := 0
var _reconnect_attempt_active := false
var _host_closing := false
var _leaving_voluntarily := false


func _ready() -> void:
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _process(_delta: float) -> void:
	if is_client and _reconnecting:
		var now := Time.get_ticks_msec()
		if now >= _reconnect_deadline_ms:
			_fail_reconnect("与房主断开连接，重连超时，已返回主菜单")
			return
		if not _reconnect_attempt_active and now >= _reconnect_next_attempt_ms:
			_attempt_reconnect()
		return
	if not is_host or not game_active or _match_core == null:
		return
	var now := Time.get_ticks_msec()
	if _host_grace_deadline_ms > 0 and now >= _host_grace_deadline_ms:
		var names: Array = []
		for index in _disconnected_indices:
			names.append(_lobby_name(int(index)))
		_abort_game_to_lobby("等待 %s 重连超时，已返回大厅" % "、".join(names))
		return
	if _is_host_paused():
		return
	if _ai_next_at_ms > 0 and now >= _ai_next_at_ms:
		if _try_ai_action():
			_after_gameplay_change()
		else:
			if _has_bots() and not _is_host_paused() and _local_phase() != "game_over":
				_ai_next_at_ms = now + ai_step_delay_ms
			else:
				_ai_next_at_ms = 0
		return
	if _turn_deadline_ms > 0 and now >= _turn_deadline_ms:
		if _try_timeout_action():
			_after_gameplay_change()
		else:
			_turn_deadline_ms = Time.get_ticks_msec() + timeout_retry_ms


func _clean_name(raw: String) -> String:
	var value := raw.strip_edges()
	if value.is_empty():
		value = "玩家"
	if value.length() > 12:
		value = value.left(12)
	return value


func _make_token() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	return bytes.hex_encode()


func _index_for_peer(peer_id: int) -> int:
	for index in range(lobby_players.size()):
		if int(lobby_players[index].get("peer_id", 0)) == peer_id:
			return index
	return -1


func player_index_for_peer(peer_id: int) -> int:
	return _index_for_peer(peer_id)


func peer_id_for_player(index: int) -> int:
	if index >= 0 and index < lobby_players.size():
		return int(lobby_players[index].get("peer_id", 0))
	return 0


func is_bot_player(index: int) -> bool:
	if index < 0 or index >= lobby_players.size():
		return false
	return bool(lobby_players[index].get("is_bot", false))


func _bot_indices() -> Array:
	var result: Array = []
	for index in range(lobby_players.size()):
		if is_bot_player(index):
			result.append(index)
	return result


func _has_bots() -> bool:
	return not _bot_indices().is_empty()


func _bot_flags() -> Array:
	var result: Array = []
	for index in range(lobby_players.size()):
		result.append(is_bot_player(index))
	return result


func _lobby_name(index: int) -> String:
	if index >= 0 and index < lobby_players.size():
		return str(lobby_players[index].get("name", "玩家"))
	return "玩家"


func _local_phase() -> String:
	return str(local_view.get("phase", ""))


func _local_is_game_over() -> bool:
	return _local_phase() == "game_over"


func is_reconnecting() -> bool:
	return _reconnecting


func get_reconnect_message() -> String:
	return _reconnect_message


func is_game_paused() -> bool:
	if is_host:
		return _is_host_paused()
	return bool(local_view.get("net", {}).get("paused", false))


func is_manual_pause_active() -> bool:
	return _manual_pause


func _is_host_paused() -> bool:
	return _manual_pause or not _disconnected_indices.is_empty()


func _pause_reason_text() -> String:
	if not _disconnected_indices.is_empty():
		var names: Array = []
		for index in _disconnected_indices:
			names.append(_lobby_name(int(index)))
		return "等待 %s 重连…" % "、".join(names)
	if _manual_pause:
		return "房主暂停了游戏"
	return ""


func _update_my_index() -> void:
	if not (is_host or is_client):
		my_index = -1
		return
	if is_host:
		my_index = 0
		return
	my_index = _index_for_peer(multiplayer.get_unique_id())


func host_game(display_name: String, port_number: int = DEFAULT_PORT) -> String:
	if is_host or is_client:
		return "已经在房间中"
	if port_number < 1024 or port_number > 65535:
		return "端口必须在 1024–65535 之间"
	var clean := _clean_name(display_name)
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(port_number, MAX_PLAYERS - 1)
	if error != OK:
		return "创建房间失败，端口可能被占用（错误码 %d）" % error
	multiplayer.multiplayer_peer = peer
	_reset_session_fields()
	is_host = true
	is_client = false
	game_active = false
	_client_joined = false
	_match_core = null
	lobby_players = [{"peer_id": 1, "name": clean, "is_bot": false}]
	my_index = 0
	my_name = clean
	host_ip = ""
	port = port_number
	local_view = {}
	_scene_change_pending = false
	emit_signal("lobby_updated")
	return ""


func join_game(address: String, port_number: int, display_name: String) -> String:
	if is_host or is_client:
		return "已经在房间中"
	var clean_address := address.strip_edges()
	if clean_address.is_empty():
		return "请输入主机的局域网 IP"
	if port_number < 1024 or port_number > 65535:
		return "端口必须在 1024–65535 之间"
	var clean := _clean_name(display_name)
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(clean_address, port_number)
	if error != OK:
		return "无法发起连接（错误码 %d）" % error
	_reset_session_fields()
	multiplayer.multiplayer_peer = peer
	is_host = false
	is_client = true
	game_active = false
	_client_joined = false
	_match_core = null
	lobby_players.clear()
	my_index = -1
	my_name = clean
	host_ip = clean_address
	port = port_number
	local_view = {}
	_scene_change_pending = false
	_client_token = _make_token()
	return ""


func start_game() -> String:
	if not is_host:
		return "只有房主可以开始游戏"
	if game_active:
		return "游戏已经开始"
	return _begin_match()


func restart_game() -> String:
	if not is_host:
		return "只有房主可以开始新一局"
	if not game_active:
		return "当前没有可以继续的房间"
	if not local_view.is_empty() and str(local_view.get("phase", "")) != "game_over":
		return "本局还没有结束"
	return _begin_match()


func _begin_match() -> String:
	if lobby_players.size() < MIN_PLAYERS:
		return "至少需要 3 名玩家（含电脑）才能开始"
	if lobby_players.size() > MAX_PLAYERS:
		return "最多支持 5 名玩家"
	var names: Array = []
	for entry in lobby_players:
		names.append(str(entry.get("name", "玩家")))
	_match_core = ClassDB.instantiate("NDHGameCore")
	if _match_core == null:
		return "无法加载规则模块 NDHGameCore"
	var config := {
		"players": names,
		"use_royal_goods": bool(game_options.get("use_royal_goods", false)),
		"hand_size": int(game_options.get("hand_size", 6)),
		"remove_random": int(game_options.get("remove_random", 0)),
	}
	var result = _parse_json(_match_core.start_game(JSON.stringify(config)))
	if not result.get("ok", false):
		_match_core = null
		return "开局失败：" + str(result.get("error", "未知错误"))
	game_active = true
	_manual_pause = false
	_disconnected_indices.clear()
	_host_grace_deadline_ms = 0
	_host_closing = false
	_turn_deadline_ms = 0
	_timeout_remaining_ms = 0
	_ai_next_at_ms = 0
	_bot_brains.clear()
	_catalog_types_cache = []
	_build_match_tokens()
	_init_bot_brains()
	_client_game_started.rpc()
	_after_gameplay_change()
	emit_signal("game_started")
	return ""


func _build_match_tokens() -> void:
	_match_tokens.clear()
	for index in range(lobby_players.size()):
		if is_bot_player(index):
			continue
		var token := ""
		if index == 0:
			token = _make_token()
		else:
			var peer := int(lobby_players[index].get("peer_id", 0))
			token = str(_join_tokens.get(peer, ""))
			if token.is_empty():
				token = _make_token()
		_match_tokens[index] = token


func _get_catalog_types() -> Array:
	if _catalog_types_cache.is_empty() and _match_core != null:
		var catalog = _parse_json(_match_core.get_catalog())
		var types = catalog.get("types", [])
		if types is Array:
			_catalog_types_cache = types
	return _catalog_types_cache


func _get_brain_for(index: int):
	if _bot_brains.has(index):
		return _bot_brains[index]
	var script_res = load("res://scripts/bot_brain.gd")
	if script_res == null:
		return null
	var types := _get_catalog_types()
	if types.is_empty():
		return null
	var difficulty := 1
	if index >= 0 and index < lobby_players.size():
		difficulty = int(lobby_players[index].get("bot_difficulty", 1))
		if not is_bot_player(index):
			difficulty = 1
	var seed_value := int(Time.get_ticks_usec() & 0x7fffffff) + index * 7919
	var brain = script_res.new(types, clampi(difficulty, 0, 2), seed_value)
	_bot_brains[index] = brain
	return brain


func _init_bot_brains() -> void:
	_bot_brains.clear()
	for index in _bot_indices():
		_get_brain_for(int(index))


func _try_ai_action() -> bool:
	for index in _bot_indices():
		if _disconnected_indices.has(index):
			continue
		var brain = _get_brain_for(int(index))
		if brain == null:
			return false
		var view = _parse_json(_match_core.get_view(int(index)))
		if str(view.get("phase", "")) == "game_over":
			return false
		var action: Dictionary = brain.decide(view, int(index))
		if action.is_empty():
			continue
		var result = _parse_json(_match_core.apply_action(int(index), JSON.stringify(action)))
		if result.get("ok", false):
			return true
		push_warning("A bot action was rejected: %s" % str(result.get("error", "unknown")))
		return false
	return false


func _try_timeout_action() -> bool:
	for index in range(lobby_players.size()):
		if _disconnected_indices.has(index):
			continue
		var brain = _get_brain_for(index)
		if brain == null:
			return false
		var view = _parse_json(_match_core.get_view(index))
		if str(view.get("phase", "")) == "game_over":
			return false
		var action: Dictionary = brain.decide(view, index)
		if action.is_empty():
			continue
		var result = _parse_json(_match_core.apply_action(index, JSON.stringify(action)))
		if result.get("ok", false):
			return true
	return false


func _after_gameplay_change() -> void:
	if not is_host or _match_core == null:
		return
	var peek = _parse_json(_match_core.get_view(0))
	if str(peek.get("phase", "")) == "game_over":
		_turn_deadline_ms = 0
		_timeout_remaining_ms = 0
		_ai_next_at_ms = 0
		_manual_pause = false
		_host_grace_deadline_ms = 0
	else:
		_ai_next_at_ms = Time.get_ticks_msec() + _initial_ai_delay_for_view(peek) if (_has_bots() and not _is_host_paused()) else 0
		_reset_turn_timer()
	_broadcast_views()


func _initial_ai_delay_for_view(view: Dictionary) -> int:
	var inspection: Variant = view.get("inspection")
	if inspection is Dictionary:
		var target := int(inspection.get("target", -1))
		var sheriff := int(view.get("sheriff", -1))
		if target >= 0 and is_bot_player(sheriff) and not is_bot_player(target) and inspection.get("offer") == null:
			# Give a human merchant a few seconds to make a formal offer before
			# an AI sheriff decides. The bot polls again shortly afterwards.
			return bot_sheriff_offer_grace_ms
	return ai_step_delay_ms


func _reset_turn_timer() -> void:
	_timeout_remaining_ms = 0
	var timeout := int(game_options.get("turn_timeout", 0))
	if is_host and game_active and timeout > 0 and not _is_host_paused():
		_turn_deadline_ms = Time.get_ticks_msec() + timeout * 1000
	else:
		_turn_deadline_ms = 0


func _store_remaining_time() -> void:
	if _turn_deadline_ms > 0:
		_timeout_remaining_ms = max(0, _turn_deadline_ms - Time.get_ticks_msec())
		_turn_deadline_ms = 0


func _resume_timeout_if_possible() -> void:
	if _turn_deadline_ms > 0 or _is_host_paused():
		return
	var timeout := int(game_options.get("turn_timeout", 0))
	if timeout <= 0 or _local_phase() == "game_over":
		return
	var remain := _timeout_remaining_ms
	if remain <= 0:
		remain = timeout * 1000
	_turn_deadline_ms = Time.get_ticks_msec() + remain
	_timeout_remaining_ms = 0


func set_host_paused(paused: bool) -> String:
	if not is_host:
		return "只有房主可以暂停游戏"
	if not game_active:
		return "当前没有进行中的对局"
	if _manual_pause == paused:
		return ""
	_manual_pause = paused
	if paused:
		_store_remaining_time()
		_ai_next_at_ms = 0
	else:
		if not _is_host_paused():
			_resume_timeout_if_possible()
			if _has_bots():
				_ai_next_at_ms = Time.get_ticks_msec() + ai_step_delay_ms
	_broadcast_views()
	return ""


func toggle_host_pause() -> String:
	return set_host_paused(not _manual_pause)


func submit_action(action: Dictionary) -> void:
	if not game_active:
		return
	if is_host:
		if _match_core == null:
			return
		if _is_host_paused():
			emit_signal("action_error", "游戏已暂停，等待房主继续")
			return
		var result = _parse_json(_match_core.apply_action(0, JSON.stringify(action)))
		if not result.get("ok", false):
			emit_signal("action_error", str(result.get("error", "操作失败")))
		else:
			_after_gameplay_change()
	elif is_client:
		if _reconnecting:
			emit_signal("action_error", "正在重新连接，请稍候")
			return
		_request_action.rpc_id(1, action)


func _broadcast_views() -> void:
	if not is_host or _match_core == null:
		return
	for index in range(lobby_players.size()):
		var view = _parse_json(_match_core.get_view(index))
		if view.is_empty():
			continue
		_augment_view(view)
		if index == 0:
			local_view = view
			emit_signal("view_updated", view)
		else:
			if _disconnected_indices.has(index):
				continue
			var peer_id := int(lobby_players[index].get("peer_id", 0))
			if peer_id > 1:
				_client_view.rpc_id(peer_id, view)


func _augment_view(view: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	var remaining := 0
	if _is_host_paused():
		remaining = _timeout_remaining_ms
	elif _turn_deadline_ms > 0:
		remaining = max(0, _turn_deadline_ms - now)
	view["bots"] = _bot_flags()
	view["net"] = {
		"paused": _is_host_paused(),
		"pause_reason": _pause_reason_text(),
		"timeout_seconds": int(game_options.get("turn_timeout", 0)),
		"remaining_ms": remaining,
		"disconnected": _disconnected_indices.duplicate(),
	}


func _parse_json(text: String) -> Variant:
	var parsed = JSON.parse_string(text)
	if parsed == null:
		return {}
	return _normalise(parsed)


func _normalise(value: Variant) -> Variant:
	if value is float:
		return int(value)
	if value is Array:
		for index in range(value.size()):
			value[index] = _normalise(value[index])
		return value
	if value is Dictionary:
		for key in value.keys():
			value[key] = _normalise(value[key])
		return value
	return value


func _reset_match_runtime() -> void:
	_match_core = null
	game_active = false
	_turn_deadline_ms = 0
	_timeout_remaining_ms = 0
	_ai_next_at_ms = 0
	_manual_pause = false
	_disconnected_indices.clear()
	_host_grace_deadline_ms = 0
	_bot_brains.clear()
	_catalog_types_cache = []
	_match_tokens.clear()
	local_view = {}


func _reset_session_fields() -> void:
	game_options = DEFAULT_GAME_OPTIONS.duplicate(true)
	host_paused = false
	_manual_pause = false
	_disconnected_indices.clear()
	_host_grace_deadline_ms = 0
	_turn_deadline_ms = 0
	_timeout_remaining_ms = 0
	_ai_next_at_ms = 0
	_bot_brains.clear()
	_catalog_types_cache = []
	_join_tokens.clear()
	_match_tokens.clear()
	_client_token = ""
	_reconnecting = false
	_reconnect_message = ""
	_reconnect_deadline_ms = 0
	_reconnect_next_attempt_ms = 0
	_reconnect_attempt_active = false
	_host_closing = false
	_leaving_voluntarily = false
	_client_joined = false


func leave_session() -> void:
	if is_client and game_active and not _reconnecting and not _leaving_voluntarily:
		_leaving_voluntarily = true
		_notify_voluntary_leave.rpc_id(1)
		get_tree().create_timer(0.25).timeout.connect(_finish_voluntary_leave)
		return
	if is_host and not _leaving_voluntarily and lobby_players.size() > 1:
		_client_host_closing.rpc()
		get_tree().create_timer(0.12).timeout.connect(_finish_host_close)
		return
	_reset_network_state()


func _finish_voluntary_leave() -> void:
	_leaving_voluntarily = false
	if _scene_change_pending:
		_passive_reset()
		return
	_reset_network_state()


func _finish_host_close() -> void:
	if is_host:
		_reset_network_state()


func _passive_reset() -> void:
	# Reset transport/session fields without forgetting the pending scene change.
	_reset_session_fields()
	is_host = false
	is_client = false
	game_active = false
	_match_core = null
	multiplayer.multiplayer_peer = null
	lobby_players.clear()
	my_index = -1
	host_ip = ""
	port = DEFAULT_PORT
	local_view = {}
	_scene_change_pending = false


func _reset_network_state() -> void:
	is_host = false
	is_client = false
	game_active = false
	_match_core = null
	multiplayer.multiplayer_peer = null
	lobby_players.clear()
	my_index = -1
	host_ip = ""
	port = DEFAULT_PORT
	local_view = {}
	_scene_change_pending = false
	_reset_session_fields()


func consume_message() -> String:
	var message := pending_message
	pending_message = ""
	return message


func go_to_main_menu(message: String = "") -> void:
	pending_message = message
	_reset_network_state()
	if _scene_change_pending:
		return
	_scene_change_pending = true
	get_tree().call_deferred("change_scene_to_file", "res://scenes/main_menu.tscn")


func _go_to_lobby(message: String = "") -> void:
	pending_message = message
	if _scene_change_pending:
		return
	_scene_change_pending = true
	get_tree().call_deferred("change_scene_to_file", "res://scenes/lobby.tscn")


func local_ipv4_addresses() -> Array:
	var result: Array = []
	for address in IP.get_local_addresses():
		if address.contains(":") or address.begins_with("127.") or address.begins_with("169.254."):
			continue
		if not result.has(address):
			result.append(address)
	return result


func add_bot(difficulty: int = 1) -> String:
	if not is_host:
		return "只有房主可以添加电脑玩家"
	if game_active:
		return "对局进行中，不能添加电脑玩家"
	if lobby_players.size() >= MAX_PLAYERS:
		return "房间已满（最多 5 名玩家）"
	var used_names: Array = []
	for entry in lobby_players:
		used_names.append(str(entry.get("name", "")))
	var bot_name := ""
	for candidate in BOT_NAMES:
		if not used_names.has(candidate):
			bot_name = candidate
			break
	if bot_name.is_empty():
		bot_name = "电脑玩家 %d" % (lobby_players.size() + 1)
	lobby_players.append({
		"peer_id": 0,
		"name": bot_name,
		"is_bot": true,
		"bot_difficulty": clampi(difficulty, 0, 2),
	})
	_sync_lobby()
	return ""


func remove_bot(index: int) -> String:
	if not is_host:
		return "只有房主可以移除电脑玩家"
	if game_active:
		return "对局进行中，不能移除电脑玩家"
	if index < 0 or index >= lobby_players.size() or not is_bot_player(index):
		return "该位置不是电脑玩家"
	lobby_players.remove_at(index)
	_sync_lobby()
	return ""


func set_game_option(key: String, value: Variant) -> String:
	if not is_host:
		return "只有房主可以修改规则选项"
	if game_active:
		return "对局进行中，不能修改规则选项"
	match key:
		"use_royal_goods":
			game_options[key] = bool(value)
		"hand_size":
			var hand_size := int(value)
			if hand_size != 6 and hand_size != 7:
				return "手牌数只能是 6 或 7"
			game_options[key] = hand_size
		"remove_random":
			var remove_random := int(value)
			if remove_random != 0 and remove_random != 10:
				return "随机移除只能是 0 或 10 张"
			game_options[key] = remove_random
		"turn_timeout":
			var timeout := int(value)
			if timeout < 0 or timeout > 600:
				return "行动限时必须在 0–600 秒之间（0 为关闭）"
			game_options[key] = timeout
		_:
			return "未知的规则选项"
	_sync_lobby()
	return ""


func _on_connected_to_server() -> void:
	if not is_client:
		return
	if _reconnecting:
		# Stay marked "in progress" while waiting for the host's rejoin reply;
		# otherwise _process would create yet another ENet peer every frame.
		_reconnect_attempt_active = true
		_reconnect_message = "已连接房主，正在恢复座位…"
		emit_signal("reconnect_state_changed", true, _reconnect_message)
		_request_rejoin.rpc_id(1, _client_token)
	else:
		_reconnect_attempt_active = false
		_request_join.rpc_id(1, my_name, _client_token)


func _on_connection_failed() -> void:
	if not is_client:
		return
	if _reconnecting:
		_reconnect_attempt_active = false
		_reconnect_next_attempt_ms = Time.get_ticks_msec() + reconnect_retry_ms
		return
	_reset_network_state()
	emit_signal("join_failed", "连接失败：请检查 IP、端口和房主是否已创建房间")


func _on_server_disconnected() -> void:
	if not is_client:
		return
	if _leaving_voluntarily:
		return
	_reconnect_attempt_active = false
	if _host_closing:
		go_to_main_menu("房主关闭了房间")
		return
	if _reconnecting:
		_reconnect_next_attempt_ms = Time.get_ticks_msec() + reconnect_retry_ms
		return
	if game_active and (local_view.is_empty() or not _local_is_game_over()):
		_start_reconnecting()
		return
	go_to_main_menu("房主关闭了房间")


func _start_reconnecting() -> void:
	if _reconnecting:
		return
	_reconnecting = true
	_reconnect_message = "连接断开，正在尝试重连…"
	_reconnect_deadline_ms = Time.get_ticks_msec() + client_reconnect_timeout_ms
	_reconnect_next_attempt_ms = Time.get_ticks_msec() + reconnect_initial_delay_ms
	_reconnect_attempt_active = false
	multiplayer.multiplayer_peer = null
	emit_signal("reconnect_state_changed", true, _reconnect_message)


func _attempt_reconnect() -> void:
	if not _reconnecting or _reconnect_attempt_active:
		return
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(host_ip, port)
	if error != OK:
		_reconnect_attempt_active = false
		_reconnect_next_attempt_ms = Time.get_ticks_msec() + reconnect_retry_ms
		return
	multiplayer.multiplayer_peer = peer
	_reconnect_attempt_active = true


func _fail_reconnect(message: String) -> void:
	if not _reconnecting and not _reconnect_attempt_active:
		return
	_reconnecting = false
	_reconnect_attempt_active = false
	_reconnect_message = ""
	emit_signal("reconnect_state_changed", false, message)
	go_to_main_menu(message)


func _on_peer_disconnected(peer_id: int) -> void:
	if not is_host:
		return
	var index := _index_for_peer(peer_id)
	if index < 0:
		return
	if game_active and not _local_is_game_over():
		if is_bot_player(index):
			return
		if not _disconnected_indices.has(index):
			_disconnected_indices.append(index)
		_store_remaining_time()
		_ai_next_at_ms = 0
		_host_grace_deadline_ms = Time.get_ticks_msec() + host_reconnect_grace_ms
		_broadcast_views()
		return
	# Lobby disconnect or post-game disconnect: remove the seat immediately.
	lobby_players.remove_at(index)
	_join_tokens.erase(peer_id)
	if game_active:
		_sync_lobby()
	else:
		_sync_lobby()


func _abort_game_to_lobby(reason: String, remove_indices: Array = []) -> void:
	if not is_host:
		return
	var to_remove: Array = []
	for index in _disconnected_indices:
		to_remove.append(int(index))
	for index in remove_indices:
		if not to_remove.has(int(index)):
			to_remove.append(int(index))
	to_remove.sort()
	to_remove.reverse()
	for index in to_remove:
		if index >= 0 and index < lobby_players.size():
			var peer := int(lobby_players[index].get("peer_id", 0))
			_join_tokens.erase(peer)
			lobby_players.remove_at(index)
	_reset_match_runtime()
	_update_my_index()
	_sync_lobby()
	_client_force_lobby.rpc(reason)
	_go_to_lobby(reason)


func _sync_lobby() -> void:
	if not is_host:
		return
	_update_my_index()
	var state := {
		"players": lobby_players.duplicate(true),
		"options": game_options.duplicate(true),
	}
	_client_lobby_state.rpc(state)
	emit_signal("lobby_updated")


@rpc("any_peer", "call_remote", "reliable")
func _request_join(player_name: String, token: String) -> void:
	if not is_host:
		return
	var sender := multiplayer.get_remote_sender_id()
	if game_active:
		_client_join_rejected.rpc_id(sender, "游戏已经开始，无法加入")
		return
	if _index_for_peer(sender) >= 0:
		return
	if lobby_players.size() >= MAX_PLAYERS:
		_client_join_rejected.rpc_id(sender, "房间已满（最多 5 人）")
		return
	lobby_players.append({"peer_id": sender, "name": _clean_name(player_name), "is_bot": false})
	_join_tokens[sender] = str(token)
	_sync_lobby()


@rpc("any_peer", "call_remote", "reliable")
func _request_rejoin(token: String) -> void:
	if not is_host:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not game_active or _match_core == null:
		_client_rejoin_failed.rpc_id(sender, "房间已不在对局中")
		return
	var seat := -1
	for key in _match_tokens.keys():
		if str(_match_tokens[key]) == str(token):
			seat = int(key)
			break
	# The new connection may arrive before the server has processed the old
	# socket's disconnect event. The secret token is the authority here; if the
	# seat is still marked connected, take it over and let the stale socket be
	# ignored when its disconnect eventually arrives.
	if seat <= 0 or seat >= lobby_players.size() or is_bot_player(seat):
		_client_rejoin_failed.rpc_id(sender, "原座位已失效，无法重连")
		return
	for index in range(lobby_players.size()):
		if index != seat and int(lobby_players[index].get("peer_id", 0)) == sender:
			_client_rejoin_failed.rpc_id(sender, "该连接已经占用了其他座位")
			return
	lobby_players[seat]["peer_id"] = sender
	_join_tokens[sender] = str(token)
	_disconnected_indices.erase(seat)
	_client_rejoin_ok.rpc_id(sender, seat)
	if _disconnected_indices.is_empty():
		_host_grace_deadline_ms = 0
		if not _manual_pause:
			_resume_timeout_if_possible()
			if _has_bots():
				_ai_next_at_ms = Time.get_ticks_msec() + ai_step_delay_ms
	_broadcast_views()
	_sync_lobby()


@rpc("any_peer", "call_remote", "reliable")
func _notify_voluntary_leave() -> void:
	if not is_host:
		return
	var sender := multiplayer.get_remote_sender_id()
	var index := _index_for_peer(sender)
	if index < 0:
		return
	if game_active and not _local_is_game_over():
		_abort_game_to_lobby("有玩家离开了房间", [index])
	else:
		lobby_players.remove_at(index)
		_join_tokens.erase(sender)
		_sync_lobby()


@rpc("any_peer", "call_remote", "reliable")
func _request_action(action: Dictionary) -> void:
	if not is_host or not game_active or _match_core == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	var index := _index_for_peer(sender)
	if index <= 0:
		return
	if _disconnected_indices.has(index):
		return
	if _is_host_paused():
		_client_action_error.rpc_id(sender, "游戏已暂停，等待房主继续")
		return
	var result = _parse_json(_match_core.apply_action(index, JSON.stringify(action)))
	if not result.get("ok", false):
		_client_action_error.rpc_id(sender, str(result.get("error", "操作失败")))
	else:
		_after_gameplay_change()


@rpc("authority", "call_remote", "reliable")
func _client_lobby_state(state: Dictionary) -> void:
	if not is_client:
		return
	lobby_players = state.get("players", [])
	game_options = state.get("options", DEFAULT_GAME_OPTIONS.duplicate(true))
	_update_my_index()
	if my_index < 0:
		return
	var first_time := not _client_joined
	_client_joined = true
	if first_time:
		emit_signal("joined_lobby")
	emit_signal("lobby_updated")


@rpc("authority", "call_remote", "reliable")
func _client_join_rejected(reason: String) -> void:
	if not is_client:
		return
	_reset_network_state()
	emit_signal("join_failed", reason)


@rpc("authority", "call_remote", "reliable")
func _client_rejoin_ok(seat_index: int) -> void:
	if not is_client:
		return
	_reconnecting = false
	_reconnect_attempt_active = false
	_reconnect_deadline_ms = 0
	_reconnect_message = ""
	_host_closing = false
	game_active = true
	my_index = seat_index
	emit_signal("reconnect_state_changed", false, "已重新连接")


@rpc("authority", "call_remote", "reliable")
func _client_rejoin_failed(reason: String) -> void:
	if not is_client:
		return
	if _reconnecting:
		_fail_reconnect(reason if not reason.is_empty() else "重连失败，已返回主菜单")
	else:
		_reset_network_state()
		emit_signal("join_failed", reason)


@rpc("authority", "call_remote", "reliable")
func _client_game_started() -> void:
	if not is_client:
		return
	_reconnecting = false
	_reconnect_attempt_active = false
	_host_closing = false
	game_active = true
	local_view = {}
	emit_signal("game_started")


@rpc("authority", "call_remote", "reliable")
func _client_view(view: Dictionary) -> void:
	if not is_client or _leaving_voluntarily:
		return
	game_active = true
	local_view = view
	emit_signal("view_updated", view)


@rpc("authority", "call_remote", "reliable")
func _client_action_error(message: String) -> void:
	if not is_client:
		return
	emit_signal("action_error", message)


@rpc("authority", "call_remote", "reliable")
func _client_force_lobby(reason: String) -> void:
	if not is_client or _leaving_voluntarily:
		return
	_reset_match_runtime()
	_reconnect_attempt_active = false
	_reconnecting = false
	_go_to_lobby(reason)


@rpc("authority", "call_remote", "reliable")
func _client_host_closing() -> void:
	if not is_client:
		return
	_host_closing = true
	_reconnecting = false
	_reconnect_attempt_active = false
	go_to_main_menu("房主关闭了房间")
