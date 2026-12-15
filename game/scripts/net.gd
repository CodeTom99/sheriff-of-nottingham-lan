extends Node
## LAN session, lobby and host-authoritative game synchronisation.
##
## The host owns the only NDHGameCore instance. Clients only receive their own
## filtered view and send action requests; hidden hands and bags never leave
## the host in another player's view.

signal lobby_updated
signal joined_lobby
signal join_failed(message: String)
signal game_started
signal view_updated(view: Dictionary)
signal action_error(message: String)

const DEFAULT_PORT := 24567
const MIN_PLAYERS := 3
const MAX_PLAYERS := 5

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

var _client_joined := false
var _match_core = null
var _scene_change_pending := false


func _ready() -> void:
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _clean_name(raw: String) -> String:
	var value := raw.strip_edges()
	if value.is_empty():
		value = "玩家"
	if value.length() > 12:
		value = value.left(12)
	return value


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


func _update_my_index() -> void:
	if not (is_host or is_client):
		my_index = -1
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
	is_host = true
	is_client = false
	game_active = false
	_client_joined = false
	_match_core = null
	lobby_players = [{"peer_id": 1, "name": clean}]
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
		return "至少需要 3 名玩家才能开始"
	if lobby_players.size() > MAX_PLAYERS:
		return "最多支持 5 名玩家"
	var names: Array = []
	for entry in lobby_players:
		names.append(str(entry.get("name", "玩家")))
	_match_core = ClassDB.instantiate("NDHGameCore")
	if _match_core == null:
		return "无法加载规则模块 NDHGameCore"
	var result = _parse_json(_match_core.start_game(JSON.stringify({"players": names})))
	if not result.get("ok", false):
		return "开局失败：" + str(result.get("error", "未知错误"))
	game_active = true
	_client_game_started.rpc()
	_broadcast_views()
	emit_signal("game_started")
	return ""


func submit_action(action: Dictionary) -> void:
	if not game_active:
		return
	if is_host:
		var result = _parse_json(_match_core.apply_action(0, JSON.stringify(action)))
		if not result.get("ok", false):
			emit_signal("action_error", str(result.get("error", "操作失败")))
		else:
			_broadcast_views()
	elif is_client:
		_request_action.rpc_id(1, action)


func _broadcast_views() -> void:
	if not is_host or _match_core == null:
		return
	for index in range(lobby_players.size()):
		var view = _parse_json(_match_core.get_view(index))
		if index == 0:
			local_view = view
			emit_signal("view_updated", view)
		else:
			var peer_id := int(lobby_players[index].get("peer_id", 0))
			if peer_id > 1:
				_client_view.rpc_id(peer_id, view)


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


func leave_session() -> void:
	_reset_network_state()


func _reset_network_state() -> void:
	is_host = false
	is_client = false
	game_active = false
	_client_joined = false
	_match_core = null
	multiplayer.multiplayer_peer = null
	lobby_players.clear()
	my_index = -1
	host_ip = ""
	port = DEFAULT_PORT
	local_view = {}
	_scene_change_pending = false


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


func _on_connected_to_server() -> void:
	if not is_client:
		return
	_request_join.rpc_id(1, my_name)


func _on_connection_failed() -> void:
	if not is_client:
		return
	_reset_network_state()
	emit_signal("join_failed", "连接失败：请检查 IP、端口和房主是否已创建房间")


func _on_server_disconnected() -> void:
	if not is_client:
		return
	go_to_main_menu("房主关闭了房间")


func _on_peer_disconnected(peer_id: int) -> void:
	if not is_host:
		return
	var index := _index_for_peer(peer_id)
	if index < 0:
		return
	lobby_players.remove_at(index)
	var already_finished := not local_view.is_empty() and str(local_view.get("phase", "")) == "game_over"
	if game_active:
		if already_finished:
			# The match is over; the remaining players can still see the final
			# scoreboard and the host can start a new match with whoever is left.
			_sync_lobby()
			return
		game_active = false
		_match_core = null
		local_view = {}
		_client_force_lobby.rpc("有玩家掉线，已返回大厅")
		_sync_lobby()
		_go_to_lobby("有玩家掉线，已返回大厅")
	else:
		_sync_lobby()


func _sync_lobby() -> void:
	if not is_host:
		return
	_update_my_index()
	var state := {"players": lobby_players.duplicate(true)}
	_client_lobby_state.rpc(state)
	emit_signal("lobby_updated")


@rpc("any_peer", "call_remote", "reliable")
func _request_join(player_name: String) -> void:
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
	lobby_players.append({"peer_id": sender, "name": _clean_name(player_name)})
	_sync_lobby()


@rpc("any_peer", "call_remote", "reliable")
func _request_action(action: Dictionary) -> void:
	if not is_host or not game_active or _match_core == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	var index := _index_for_peer(sender)
	if index <= 0:
		return
	var result = _parse_json(_match_core.apply_action(index, JSON.stringify(action)))
	if not result.get("ok", false):
		_client_action_error.rpc_id(sender, str(result.get("error", "操作失败")))
	else:
		_broadcast_views()


@rpc("authority", "call_remote", "reliable")
func _client_lobby_state(state: Dictionary) -> void:
	if not is_client:
		return
	lobby_players = state.get("players", [])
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
func _client_game_started() -> void:
	if not is_client:
		return
	game_active = true
	local_view = {}
	emit_signal("game_started")


@rpc("authority", "call_remote", "reliable")
func _client_view(view: Dictionary) -> void:
	if not is_client:
		return
	# Accept views even if the start notification is still in flight; the
	# scene switch listens for game_started while the view is kept here.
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
	if not is_client:
		return
	game_active = false
	local_view = {}
	_go_to_lobby(reason)
