extends SceneTree
## Verifies host-side action timeout: when a human gate is pending and the
## host sends no action, the engine advances automatically after the configured
## short test timeout. No action is submitted for the host in this test.

const TEST_PORT := 24632

var net
var action_errors: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _on_action_error(message: String) -> void:
	action_errors.append(message)


func _host_only_gate(view: Dictionary) -> String:
	var phase := str(view.get("phase", ""))
	var me: Dictionary = {}
	var players: Array = view.get("players", [])
	if not players.is_empty():
		me = players[0]
	if phase == "market" and int(view.get("market", {}).get("current", -1)) == 0:
		return "market"
	if phase == "declaration" and int(view.get("declaration", {}).get("current", -1)) == 0:
		return "declaration"
	if phase == "inspection" and int(view.get("inspection", {}).get("target", -1)) == -1 and int(view.get("sheriff", -1)) == 0:
		return "inspection"
	if phase == "round_end" and int(view.get("sheriff", -1)) == 0:
		return "round_end"
	# A load phase where every bot has locked and only the host bag is pending.
	if phase == "load" and int(view.get("sheriff", -1)) != 0 and not bool(me.get("bag_locked", true)):
		var bots_locked := true
		for index in range(1, players.size()):
			if not bool(players[index].get("bag_locked", false)):
				bots_locked = false
		if bots_locked:
			return "load"
	return ""


func _run() -> void:
	await process_frame
	net = root.get_node("Net")
	net.action_error.connect(_on_action_error)
	net.ai_step_delay_ms = 30
	net.bot_sheriff_offer_grace_ms = 150
	var err: String = net.host_game("TimerHost", TEST_PORT)
	if err.is_empty():
		err = net.add_bot(1)
	if err.is_empty():
		err = net.add_bot(2)
	if err.is_empty():
		err = net.set_game_option("turn_timeout", 1)
	if err.is_empty():
		err = net.start_game()
	if not err.is_empty():
		print("TIMEOUT_AUTO_FAILED setup: ", err)
		quit(1)
		return
	var deadline := Time.get_ticks_msec() + 15000
	var gate := ""
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
		if net.local_view.is_empty():
			continue
		gate = _host_only_gate(net.local_view)
		if not gate.is_empty():
			break
	if gate.is_empty():
		print("TIMEOUT_AUTO_FAILED no host-only gate reached phase=", net.local_view.get("phase", "<none>"), " round=", net.local_view.get("round", 0))
		net.leave_session()
		quit(1)
		return
	var before_log: int = (net.local_view.get("log", []) as Array).size()
	var before_round := int(net.local_view.get("round", 0))
	var before_phase := str(net.local_view.get("phase", ""))
	var before_market := JSON.stringify(net.local_view.get("market", {}))
	var before_decl := JSON.stringify(net.local_view.get("declaration", {}))
	var before_inspect := JSON.stringify(net.local_view.get("inspection", {}))
	var before_players := JSON.stringify(net.local_view.get("players", []))
	print("TIMEOUT_AUTO_GATE ", gate, " after_ms=", 0, " timeout=1s")
	await create_timer(0.35).timeout
	var early_changed := JSON.stringify(net.local_view.get("players", [])) != before_players or JSON.stringify(net.local_view.get("market", {})) != before_market \
		or JSON.stringify(net.local_view.get("declaration", {})) != before_decl or JSON.stringify(net.local_view.get("inspection", {})) != before_inspect \
		or int(net.local_view.get("round", 0)) != before_round or str(net.local_view.get("phase", "")) != before_phase
	await create_timer(1.25).timeout
	var after_log: int = (net.local_view.get("log", []) as Array).size()
	var after_phase := str(net.local_view.get("phase", ""))
	var changed := after_log > before_log or after_phase != before_phase or JSON.stringify(net.local_view.get("players", [])) != before_players
	var ok := changed and not early_changed and action_errors.is_empty()
	print("TIMEOUT_AUTO_", "OK" if ok else "FAILED", " gate=", gate, " before_log=", before_log, " after_log=", after_log,
		" phase=", before_phase, "->", after_phase, " early_changed=", early_changed, " errors=", action_errors.size())
	net.leave_session()
	await create_timer(0.4).timeout
	quit(0 if ok else 1)
