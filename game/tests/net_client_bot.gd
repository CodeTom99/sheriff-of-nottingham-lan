extends SceneTree
## Headless client used by the LAN integration test. Run with:
##   godot --headless --path game --script res://tests/net_client_bot.gd -- ClientName

const BotLogic = preload("res://tests/net_bot_logic.gd")
const TEST_PORT := 24601


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var my_name := "ClientBot"
	if args.size() > 0:
		my_name = str(args[0])
	var net = root.get_node("Net")
	var error: String = net.join_game("127.0.0.1", TEST_PORT, my_name)
	if error != "":
		print("CLIENT_ERROR ", error)
		quit(1)
		return
	print("CLIENT_CONNECTING name=", my_name)

	var start_ms := Time.get_ticks_msec()
	var game_over_ms := -1
	while Time.get_ticks_msec() - start_ms < 90000:
		await create_timer(0.05).timeout
		if not net.is_client and not net.is_host:
			print("CLIENT_CONNECTION_FAILED name=", my_name)
			quit(1)
			return
		# v1.2: every human must ready up in the lobby before the host can start.
		if net.is_client and not net.game_active and net.my_index >= 0 and net.my_index < net.lobby_players.size():
			if not bool(net.lobby_players[net.my_index].get("ready", false)):
				var ready_error: String = net.set_ready(true)
				if not ready_error.is_empty():
					print("CLIENT_READY_ERROR name=", my_name, " ", ready_error)
			continue
		if not net.game_active or net.local_view.is_empty():
			continue
		var view: Dictionary = net.local_view
		if str(view.get("phase", "")) == "game_over":
			if game_over_ms < 0:
				game_over_ms = Time.get_ticks_msec()
				print("CLIENT_GAME_OVER name=", my_name, " rounds=", view.get("round"))
			if Time.get_ticks_msec() - game_over_ms >= 350:
				quit(0)
				return
			continue
		var action: Dictionary = BotLogic.next_action(view, int(net.my_index))
		if not action.is_empty():
			net.submit_action(action)
			await create_timer(0.12).timeout
	print("CLIENT_TIMEOUT name=", my_name, " phase=", net.local_view.get("phase", "<none>"))
	quit(1)
