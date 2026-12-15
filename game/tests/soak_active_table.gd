extends SceneTree
## Drives the real table scene through several full games while applying every
## action directly to a local rule engine and re-rendering the UI. This is a
## leak/stability soak for the per-view UI rebuild path.
##   godot --headless --path game --script res://tests/soak_active_table.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const GAMES := 2
const PLAYER_COUNT := 5

var net
var table
var core
var updates := 0


func _initialize() -> void:
	call_deferred("_run")


func _view_for(viewer: int) -> Dictionary:
	return net._parse_json(core.call("get_view", viewer))


func _stats(tag: String) -> void:
	var static_mem := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var static_max := Performance.get_monitor(Performance.MEMORY_STATIC_MAX) / 1048576.0
	var objects := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var resources := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	print("SOAK_ACTIVE %s updates=%d static_mem_mb=%.1f static_max_mb=%.1f objects=%d resources=%d nodes=%d orphans=%d" % [
		tag, updates, static_mem, static_max, objects, resources, nodes, orphans])


func _push_view() -> void:
	var view := _view_for(0)
	table._on_view_updated(view)
	updates += 1
	await process_frame
	if updates % 50 == 0:
		_stats("progress")


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	var names: Array = []
	for index in range(PLAYER_COUNT):
		names.append("玩家%d" % (index + 1))
	core = ClassDB.instantiate("NDHGameCore")
	core.call("start_game", JSON.stringify({"players": names, "seed": 1001, "starting_sheriff": 0}))
	net.is_host = true
	net.is_client = false
	net.game_active = true
	net.my_index = 0
	net.lobby_players = []
	for index in range(PLAYER_COUNT):
		net.lobby_players.append({"peer_id": index + 1, "name": names[index]})
	net.local_view = _view_for(0)
	net._match_core = core
	change_scene_to_file("res://scenes/game_table.tscn")
	await create_timer(0.3).timeout
	while current_scene == null or current_scene.scene_file_path != "res://scenes/game_table.tscn":
		await create_timer(0.05).timeout
	table = current_scene
	await process_frame
	await process_frame
	_stats("initial")

	for game_index in range(GAMES):
		if game_index > 0:
			core = ClassDB.instantiate("NDHGameCore")
			core.call("start_game", JSON.stringify({
				"players": names, "seed": 1000 + game_index, "starting_sheriff": game_index % PLAYER_COUNT,
			}))
			net._match_core = core
		var guard := 0
		while guard < 1000:
			guard += 1
			var phase := str(core.call("get_view", 0))
			var parsed: Dictionary = net._parse_json(phase)
			if str(parsed.get("phase", "")) == "game_over":
				break
			var acted := false
			for player in range(PLAYER_COUNT):
				var action: Dictionary = BotLogic.next_action(_view_for(player), player)
				if not action.is_empty():
					var result: Dictionary = net._parse_json(core.call("apply_action", player, JSON.stringify(action)))
					if result.get("ok", false):
						acted = true
					else:
						print("SOAK_ACTION_ERROR ", action, " ", result)
					break
			if not acted:
				print("SOAK_STUCK game=", game_index, " phase=", parsed.get("phase"))
				break
			await _push_view()
		await _push_view()
		_stats("game_%d_done" % (game_index + 1))
		await create_timer(0.2).timeout
	_stats("end")
	quit(0)
