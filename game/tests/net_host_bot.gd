extends SceneTree
## Headless host used by the LAN integration test. Run with:
##   godot --headless --path game --script res://tests/net_host_bot.gd

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24601
const WANT_PLAYERS := 3


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var net = root.get_node("Net")
	var error: String = net.host_game("HostBot", TEST_PORT)
	if error != "":
		print("HOST_ERROR ", error)
		quit(1)
		return
	print("HOST_READY port=", TEST_PORT)

	var start_ms := Time.get_ticks_msec()
	var started := false
	var game_over_ms := -1
	while Time.get_ticks_msec() - start_ms < 90000:
		await create_timer(0.05).timeout
		if not started:
			if net.lobby_players.size() >= WANT_PLAYERS and net.all_humans_ready():
				var start_error: String = net.start_game()
				if start_error == "":
					started = true
					print("HOST_GAME_STARTED players=", net.lobby_players.size())
				else:
					print("HOST_START_ERROR ", start_error)
			continue
		var view: Dictionary = net.local_view
		if view.is_empty():
			continue
		if str(view.get("phase", "")) == "game_over":
			if game_over_ms < 0:
				game_over_ms = Time.get_ticks_msec()
				var go: Dictionary = view.get("game_over", {})
				print("HOST_GAME_OVER rounds=", view.get("round"), " winners=", go.get("winners"), " scores=", go.get("scoreboard"))
			if Time.get_ticks_msec() - game_over_ms >= 1500:
				quit(0)
				return
			continue
		await _pump(net, int(net.my_index))
	print("HOST_TIMEOUT phase=", net.local_view.get("phase", "<none>"))
	quit(1)


func _pump(net, my_index: int) -> void:
	var action: Dictionary = BotLogic.next_action(net.local_view, my_index)
	if action.is_empty():
		return
	net.submit_action(action)
	await create_timer(0.12).timeout
