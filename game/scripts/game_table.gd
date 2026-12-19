extends Control
## Main game table. The host owns the rule engine; every screen renders the
## local player's filtered view received through Net.

const Kit = preload("res://scripts/ui_kit.gd")
const LogFormatter = preload("res://scripts/log_formatter.gd")
const RulesReference = preload("res://scripts/rules_reference.gd")
const ProfileOverlay = preload("res://scripts/profile_overlay.gd")
const TIPS_SEEN_PATH := "user://tips_seen_v1"

const PHASE_NAMES := {
	"market": "市场阶段",
	"load": "装袋阶段",
	"declaration": "申报阶段",
	"inspection": "检查阶段",
	"round_end": "本轮结束",
	"game_over": "游戏结束",
}

const PHASE_HINTS := {
	"market": "按顺序换牌：弃掉 0–5 张手牌，再从弃牌堆（优先）和牌堆补回。",
	"load": "所有商人同时把 1–5 张手牌装进袋子；封袋后不能更改。",
	"declaration": "向关长申报一种合法货物，数量必须等于袋中卡片数；种类可以撒谎。",
	"inspection": "关长逐袋决定：接受贿赂放行、直接放行，或开袋检查。",
	"round_end": "本轮所有袋子处理完毕，由关长结束本轮。",
	"game_over": "本局结束。",
}

var _view: Dictionary = {}
var _my_index := -1
var _hand_types: Array = []
var _selected_hand_indices: Array = []
var _last_hand_signature := ""
var _notice_text := ""
var _notice_until_ms := 0
var _notice_is_error := true
var _offer_dialog_requested := false
var _rules_overlay: Control
var _sfx_script = null
var _log_sfx_seen := -1
var _last_timer_second := -1
var _game_over_sfx_played := false
var _profile_store_script = null
var _profile_game_serial := 0
var _profile_phase_was_game_over := false
var _profile_recorded_key := ""
var _new_achievements_for_modal: Array = []
var _voice_settings_overlay: Control

var _round_label: Label
var _phase_label: Label
var _sheriff_label: Label
var _options_label: Label
var _timer_label: Label
var _pause_button: Button
var _local_label: Label
var _players_row: HBoxContainer
var _market_row: HBoxContainer
var _action_panel: PanelContainer
var _action_scroll: ScrollContainer
var _action_box: VBoxContainer
var _hand_header: Label
var _hand_row: HBoxContainer
var _log_scroll: ScrollContainer
var _log_text: RichTextLabel
var _voice_slot: VBoxContainer
var _voice_status_label: Label
var _voice_ptt_button: Button
var _voice_mic_check: CheckBox
var _voice_deafen_check: CheckBox

var _overlay: Control
var _modal_kind := ""
var _modal_signature := ""
var _modal_error_label: Label
var _reconnect_overlay: Control
var _reconnect_label: Label
var _timer_remaining_ms := 0
var _timer_anchor_ms := 0
var _timer_timeout_seconds := 0

# Market controls.
var _market_left_spin: SpinBox
var _market_right_spin: SpinBox
var _market_pile_option: OptionButton

# Declaration controls.
var _declare_option: OptionButton

# Inspection controls.
var _inspect_pile_option: OptionButton

# Offer dialog controls.
var _offer_gold_spin: SpinBox
var _offer_stand_spins: Dictionary = {}
var _offer_bag_spins: Dictionary = {}
var _offer_bag_count_label: Label

# Debt payment controls.
var _pay_spins: Dictionary = {}
var _pay_summary_label: Label
var _pay_confirm_button: Button


func _ready() -> void:
	theme = Kit.make_theme()
	Kit.add_background(self, 0.34)
	_build_ui()
	_setup_voice_ui()
	Net.view_updated.connect(_on_view_updated)
	Net.action_error.connect(_on_action_error)
	Net.reconnect_state_changed.connect(_on_reconnect_state_changed)
	Voice.voice_state_changed.connect(_update_voice_ui)
	Voice.start_voice()
	_update_voice_ui()
	_view = Net.local_view.duplicate(true)
	if not _view.is_empty():
		_my_index = int(_view.get("you", Net.my_index))
		var initial_log: Variant = _view.get("log", [])
		if initial_log is Array:
			_log_sfx_seen = (initial_log as Array).size()
		_update_timer_from_view(_view)
		_handle_game_over_sfx()
		_update_profile_recording()
		_render_all()
	_update_reconnect_overlay(Net.is_reconnecting(), Net.get_reconnect_message())
	call_deferred("_maybe_show_first_rules")


func _exit_tree() -> void:
	if has_node("/root/Voice"):
		Voice.release_ptt()
		Voice.stop_voice()


func _process(_delta: float) -> void:
	if _timer_label == null or not is_instance_valid(_timer_label) or _view.is_empty():
		return
	if _timer_timeout_seconds <= 0:
		_timer_label.visible = false
		return
	_timer_label.visible = true
	if bool(_net_meta().get("paused", false)) or Net.is_reconnecting():
		_timer_label.text = "限时 %ds（暂停）" % int(ceil(_timer_remaining_ms / 1000.0))
		_timer_label.add_theme_color_override("font_color", Kit.MUTED)
		_last_timer_second = -1
		return
	var elapsed := Time.get_ticks_msec() - _timer_anchor_ms
	var remaining: int = maxi(0, _timer_remaining_ms - elapsed)
	_timer_label.text = "限时 %ds" % int(ceil(remaining / 1000.0))
	_timer_label.add_theme_color_override("font_color", Kit.RED if remaining <= 10000 else Kit.GOLD_BRIGHT)
	if remaining > 0 and remaining <= 10000:
		var second := int(ceil(remaining / 1000.0))
		if second != _last_timer_second:
			_last_timer_second = second
			_play_sfx("timer")
	else:
		_last_timer_second = -1


func _unhandled_input(event: InputEvent) -> void:
	if Net.is_reconnecting():
		return
	if _voice_settings_overlay != null and is_instance_valid(_voice_settings_overlay):
		return
	if has_node("ProfileOverlay"):
		return
	if event.is_action_pressed("voice_ptt"):
		Voice.set_ptt(true)
		get_viewport().set_input_as_handled()
	elif event.is_action_released("voice_ptt"):
		Voice.set_ptt(false)
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		Voice.release_ptt()


func _build_ui() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	# Top bar.
	var top_panel := Kit.make_panel(Kit.flat_style(Color(0.06, 0.043, 0.03, 0.93), Color("#4c3925"), 1, 10, 14, 6))
	column.add_child(top_panel)
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 18)
	top_panel.add_child(top_row)
	_round_label = Kit.make_label("", 19, Kit.GOLD_BRIGHT)
	top_row.add_child(_round_label)
	_phase_label = Kit.make_label("", 19, Kit.PARCHMENT)
	top_row.add_child(_phase_label)
	_sheriff_label = Kit.make_label("", 17, Kit.TEXT)
	top_row.add_child(_sheriff_label)
	_options_label = Kit.make_label("", 14, Kit.GOLD_DIM)
	top_row.add_child(_options_label)
	var top_spacer := Control.new()
	top_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(top_spacer)
	_local_label = Kit.make_label("", 17, Kit.TEXT)
	top_row.add_child(_local_label)
	_timer_label = Kit.make_label("", 17, Kit.GOLD_BRIGHT)
	_timer_label.visible = false
	top_row.add_child(_timer_label)
	_pause_button = Kit.make_button("暂停游戏", "ghost")
	_pause_button.custom_minimum_size = Vector2(110, 32)
	_pause_button.visible = false
	top_row.add_child(_pause_button)
	_pause_button.pressed.connect(_on_pause_pressed)
	var rules_button := Kit.make_button("规则", "ghost")
	rules_button.custom_minimum_size = Vector2(72, 32)
	top_row.add_child(rules_button)
	rules_button.pressed.connect(_open_rules)
	var leave_button := Kit.make_button("离开牌桌", "ghost")
	leave_button.custom_minimum_size = Vector2(118, 32)
	top_row.add_child(leave_button)
	leave_button.pressed.connect(_on_leave_pressed)

	# Main area.
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	column.add_child(body)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 8)
	body.add_child(left)

	_players_row = HBoxContainer.new()
	_players_row.add_theme_constant_override("separation", 8)
	left.add_child(_players_row)

	var market_panel := Kit.make_panel(Kit.flat_style(Color(0.07, 0.052, 0.035, 0.82), Color("#433221"), 1, 10, 12, 6))
	left.add_child(market_panel)
	var market_box := VBoxContainer.new()
	market_box.add_theme_constant_override("separation", 2)
	market_panel.add_child(market_box)
	market_box.add_child(Kit.make_label("市场 · 鼠标悬停弃牌堆可查看整堆顺序", 15, Kit.GOLD))
	_market_row = HBoxContainer.new()
	_market_row.add_theme_constant_override("separation", 28)
	_market_row.alignment = BoxContainer.ALIGNMENT_CENTER
	market_box.add_child(_market_row)

	_action_panel = Kit.make_panel(Kit.flat_style(Color(0.085, 0.061, 0.041, 0.93), Color("#5d452c"), 1, 10, 14, 8))
	_action_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(_action_panel)
	_action_scroll = ScrollContainer.new()
	_action_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_action_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_action_panel.add_child(_action_scroll)
	_action_box = VBoxContainer.new()
	_action_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_action_box.add_theme_constant_override("separation", 6)
	_action_scroll.add_child(_action_box)

	_hand_header = Kit.make_label("你的手牌", 15, Kit.GOLD)
	_hand_header.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.65))
	_hand_header.add_theme_constant_override("shadow_offset_x", 1)
	_hand_header.add_theme_constant_override("shadow_offset_y", 1)
	left.add_child(_hand_header)
	_hand_row = HBoxContainer.new()
	_hand_row.add_theme_constant_override("separation", 8)
	_hand_row.custom_minimum_size = Vector2(0, 160)
	left.add_child(_hand_row)

	var sidebar := VBoxContainer.new()
	sidebar.custom_minimum_size = Vector2(330, 0)
	sidebar.add_theme_constant_override("separation", 8)
	body.add_child(sidebar)
	var log_panel := Kit.make_panel(Kit.flat_style(Color(0.07, 0.052, 0.035, 0.88), Color("#433221"), 1, 10, 10, 8))
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sidebar.add_child(log_panel)
	var log_box := VBoxContainer.new()
	log_box.add_theme_constant_override("separation", 5)
	log_panel.add_child(log_box)
	log_box.add_child(Kit.make_label("桌面记录", 16, Kit.GOLD))
	_log_scroll = ScrollContainer.new()
	_log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	log_box.add_child(_log_scroll)
	_log_text = RichTextLabel.new()
	_log_text.bbcode_enabled = true
	_log_text.fit_content = true
	_log_text.scroll_active = false
	_log_text.selection_enabled = false
	_log_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_text.add_theme_font_size_override("normal_font_size", 15)
	_log_text.add_theme_font_size_override("bold_font_size", 15)
	_log_scroll.add_child(_log_text)

	_voice_slot = VBoxContainer.new()
	_voice_slot.add_theme_constant_override("separation", 8)
	sidebar.add_child(_voice_slot)

	# Modal overlay (on top of everything).
	_overlay = Control.new()
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_overlay)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.visible = false

	# Client reconnection overlay (above the normal modals).
	_reconnect_overlay = Control.new()
	_reconnect_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_reconnect_overlay.z_index = 90
	_reconnect_overlay.visible = false
	add_child(_reconnect_overlay)
	_reconnect_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var reconnect_dim := ColorRect.new()
	reconnect_dim.color = Color(0.025, 0.017, 0.011, 0.88)
	reconnect_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_reconnect_overlay.add_child(reconnect_dim)
	var reconnect_center := CenterContainer.new()
	reconnect_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_reconnect_overlay.add_child(reconnect_center)
	var reconnect_panel := Kit.make_panel(Kit.flat_style(Color(0.105, 0.075, 0.05, 0.98), Color("#9d7e48"), 2, 14, 30, 24))
	reconnect_panel.custom_minimum_size = Vector2(620, 0)
	reconnect_center.add_child(reconnect_panel)
	var reconnect_box := VBoxContainer.new()
	reconnect_box.add_theme_constant_override("separation", 12)
	reconnect_panel.add_child(reconnect_box)
	reconnect_box.add_child(Kit.make_title("连接断开", 34))
	_reconnect_label = Kit.make_label("连接断开，正在尝试重连…", 19, Kit.TEXT, true)
	reconnect_box.add_child(_reconnect_label)
	reconnect_box.add_child(Kit.make_label("你的座位和当前牌局会为你保留一段时间。重连成功后会回到原来的牌桌。", 15, Kit.MUTED, true))
	var reconnect_buttons := HBoxContainer.new()
	reconnect_buttons.alignment = BoxContainer.ALIGNMENT_END
	reconnect_box.add_child(reconnect_buttons)
	var reconnect_cancel := Kit.make_button("返回主菜单", "ghost")
	reconnect_cancel.pressed.connect(_cancel_reconnect)
	reconnect_buttons.add_child(reconnect_cancel)


func _open_rules() -> void:
	if _rules_overlay != null and is_instance_valid(_rules_overlay):
		return
	var options: Dictionary = _view.get("options", {})
	var net_meta: Dictionary = _view.get("net", {})
	if net_meta.has("timeout_seconds"):
		options["turn_timeout"] = int(net_meta.get("timeout_seconds", 0))
	_rules_overlay = RulesReference.show_overlay(self, options, Callable(self, "_on_rules_closed"))


func _on_rules_closed() -> void:
	_rules_overlay = null
	_mark_tips_seen()


func _mark_tips_seen() -> void:
	if FileAccess.file_exists(TIPS_SEEN_PATH):
		return
	var file := FileAccess.open(TIPS_SEEN_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string("1")
		file.close()


func _maybe_show_first_rules() -> void:
	if OS.get_cmdline_args().has("--script"):
		return
	if FileAccess.file_exists(TIPS_SEEN_PATH):
		return
	if _view.is_empty():
		# Usually the first view arrived during the scene switch; if not, wait
		# so the optional-rule summary reflects the actual match.
		call_deferred("_maybe_show_first_rules")
		return
	_open_rules()


func _setup_voice_ui() -> void:
	Kit.clear_children(_voice_slot)
	var panel := Kit.make_panel(Kit.flat_style(Color(0.07, 0.052, 0.035, 0.9), Color("#433221"), 1, 10, 12, 10))
	_voice_slot.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	box.add_child(Kit.make_label("游戏内语音", 16, Kit.GOLD))
	_voice_status_label = Kit.make_label("", 14, Kit.MUTED, true)
	box.add_child(_voice_status_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	_voice_ptt_button = Kit.make_button("按住说话 (V)", "primary")
	_voice_ptt_button.custom_minimum_size = Vector2(165, 38)
	row.add_child(_voice_ptt_button)
	_voice_ptt_button.button_down.connect(_on_ptt_down)
	_voice_ptt_button.button_up.connect(_on_ptt_up)
	var voice_settings_button := Kit.make_button("语音设置", "ghost")
	voice_settings_button.custom_minimum_size = Vector2(80, 38)
	row.add_child(voice_settings_button)
	voice_settings_button.pressed.connect(_open_voice_settings)
	_voice_mic_check = CheckBox.new()
	_voice_mic_check.text = "静音自己"
	_voice_mic_check.toggled.connect(_on_mic_muted_toggled)
	box.add_child(_voice_mic_check)
	_voice_deafen_check = CheckBox.new()
	_voice_deafen_check.text = "关闭收听"
	_voice_deafen_check.toggled.connect(_on_deafen_toggled)
	box.add_child(_voice_deafen_check)
	box.add_child(Kit.make_label("按住 V 或按住按钮说话；只在牌桌内启用，声级按局域网设计。", 12, Kit.MUTED, true))


func _open_voice_settings() -> void:
	if _voice_settings_overlay != null and is_instance_valid(_voice_settings_overlay):
		return
	if has_node("/root/Voice"):
		Voice.release_ptt()
	var script_res = load("res://scripts/voice_settings_overlay.gd")
	if script_res == null:
		_set_action_notice("语音设置模块未能加载。", true)
		return
	_voice_settings_overlay = script_res.call("show_overlay", self, Callable(self, "_on_voice_settings_closed"))


func _on_voice_settings_closed() -> void:
	_voice_settings_overlay = null


func _on_ptt_down() -> void:
	Voice.set_ptt(true)


func _on_ptt_up() -> void:
	Voice.set_ptt(false)


func _on_mic_muted_toggled(muted: bool) -> void:
	Voice.set_mic_muted(muted)


func _on_deafen_toggled(deafened: bool) -> void:
	Voice.set_deafened(deafened)


func _update_voice_ui() -> void:
	if _voice_status_label == null or not is_instance_valid(_voice_status_label):
		return
	if _voice_mic_check != null:
		_voice_mic_check.set_pressed_no_signal(Voice.is_mic_muted())
	if _voice_deafen_check != null:
		_voice_deafen_check.set_pressed_no_signal(Voice.is_deafened())
	var status := ""
	var color := Kit.MUTED
	if not Voice.is_active():
		status = "语音未启用。请确认在牌桌内且已经进入房间。"
	elif Voice.is_mic_muted():
		status = "麦克风已静音，别人听不到你。"
		color = Kit.RED
	elif Voice.is_ptt_down():
		status = "正在说话…（松开停止）"
		color = Kit.GOLD_BRIGHT
	else:
		status = "按住 V 或按住按钮说话；松开即停。"
		color = Kit.MUTED
	if Voice.is_deafened():
		status += " 已关闭收听。"
		color = Kit.RED if Voice.is_mic_muted() else color
	_voice_status_label.text = status
	_voice_status_label.add_theme_color_override("font_color", color)
	if _voice_ptt_button != null:
		_voice_ptt_button.text = "正在说话…" if Voice.is_ptt_down() else "按住说话 (V)"
		_voice_ptt_button.disabled = not Voice.is_active()


func _phase() -> String:
	return str(_view.get("phase", ""))


func _net_meta() -> Dictionary:
	var meta = _view.get("net", {})
	return meta if meta is Dictionary else {}


func _options() -> Dictionary:
	var options = _view.get("options", {})
	return options if options is Dictionary else {}


func _active_type_count() -> int:
	return 15 if bool(_options().get("use_royal_goods", false)) else 8


func _hand_limit() -> int:
	return int(_options().get("hand_size", 6))


func _update_timer_from_view(view: Dictionary) -> void:
	var meta: Variant = view.get("net")
	if not (meta is Dictionary):
		_timer_timeout_seconds = 0
		_timer_remaining_ms = 0
		_timer_anchor_ms = Time.get_ticks_msec()
		return
	_timer_timeout_seconds = int(meta.get("timeout_seconds", 0))
	_timer_remaining_ms = max(0, int(meta.get("remaining_ms", 0)))
	_timer_anchor_ms = Time.get_ticks_msec()


func _on_reconnect_state_changed(reconnecting: bool, message: String) -> void:
	_update_reconnect_overlay(reconnecting, message)


func _update_reconnect_overlay(reconnecting: bool, message: String) -> void:
	if _reconnect_overlay == null or not is_instance_valid(_reconnect_overlay):
		return
	_reconnect_overlay.visible = reconnecting
	if reconnecting and _reconnect_label != null:
		_reconnect_label.text = message if not message.is_empty() else "连接断开，正在尝试重连…"
	if not reconnecting:
		if has_node("/root/Voice"):
			Voice.release_ptt()


func _cancel_reconnect() -> void:
	Net.leave_session()
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")


func _on_pause_pressed() -> void:
	if not Net.is_host:
		return
	var error := Net.set_host_paused(not Net.is_manual_pause_active())
	if not error.is_empty():
		_set_action_notice(error, true)


func _player_name(index: int) -> String:
	var players: Array = _view.get("players", [])
	if index >= 0 and index < players.size():
		return str(players[index].get("name", "玩家"))
	return "玩家"


func _local_player() -> Dictionary:
	var players: Array = _view.get("players", [])
	if _my_index >= 0 and _my_index < players.size():
		return players[_my_index]
	return {}


func _on_view_updated(view: Dictionary) -> void:
	if view.is_empty():
		return
	_view = view
	_my_index = int(view.get("you", _my_index))
	_update_timer_from_view(view)
	_play_log_sfx()
	_handle_game_over_sfx()
	_update_profile_recording()
	_render_all()


func _play_sfx(event: String) -> void:
	if _sfx_script == null:
		_sfx_script = load("res://scripts/sfx.gd")
	if _sfx_script != null:
		_sfx_script.call("play", event)


func _play_log_sfx() -> void:
	var entries: Variant = _view.get("log", [])
	if not (entries is Array):
		return
	var arr: Array = entries
	if _log_sfx_seen < 0:
		_log_sfx_seen = arr.size()
		return
	if arr.size() < _log_sfx_seen:
		_log_sfx_seen = 0
	for index in range(_log_sfx_seen, arr.size()):
		_sfx_for_event(arr[index])
	_log_sfx_seen = arr.size()


func _sfx_for_event(event: Variant) -> void:
	if not (event is Dictionary):
		return
	var kind := str(event.get("event", ""))
	var actor := int(event.get("player", -1))
	match kind:
		"market_draw":
			if actor == _my_index:
				_play_sfx("discard" if _counts_total(event.get("set_aside", [])) > 0 else "select")
		"bag_loaded":
			if actor == _my_index:
				_play_sfx("seal")
		"declared":
			if actor == _my_index:
				_play_sfx("declare")
		"target_selected":
			if int(event.get("sheriff", -1)) == _my_index:
				_play_sfx("select")
		"bag_passed":
			if bool(event.get("bribed", false)):
				_play_sfx("coin")
			elif actor == _my_index or int(event.get("sheriff", -1)) == _my_index:
				_play_sfx("pass")
		"bag_inspected":
			if int(event.get("sheriff", -1)) == _my_index:
				_play_sfx("inspect")
		"payment":
			if int(event.get("from", -1)) == _my_index or int(event.get("to", -1)) == _my_index:
				_play_sfx("coin")
		"debt_paid":
			if int(event.get("from", -1)) == _my_index or int(event.get("to", -1)) == _my_index:
				_play_sfx("coin")


func _handle_game_over_sfx() -> void:
	if _phase() != "game_over":
		_game_over_sfx_played = false
		return
	if _game_over_sfx_played:
		return
	_game_over_sfx_played = true
	var winners: Variant = _view.get("game_over", {}).get("winners", [])
	var won := winners is Array and (winners as Array).has(_my_index)
	_play_sfx("win" if won else "lose")


func _update_profile_recording() -> void:
	var is_over := _phase() == "game_over"
	if not is_over:
		_profile_phase_was_game_over = false
		_profile_recorded_key = ""
		_new_achievements_for_modal = []
		return
	if not _profile_phase_was_game_over:
		_profile_phase_was_game_over = true
		_profile_game_serial += 1
		_profile_recorded_key = ""
		_new_achievements_for_modal = []
	if not _profile_recorded_key.is_empty():
		return
	if OS.get_cmdline_args().has("--script"):
		return
	if _profile_store_script == null:
		_profile_store_script = load("res://scripts/profile_store.gd")
	if _profile_store_script == null:
		return
	var key := "%d|%d|%d" % [Time.get_unix_time_from_system(), _my_index, _profile_game_serial]
	_profile_recorded_key = key
	var unlocked: Variant = _profile_store_script.call("record_game", _view, _my_index, key)
	if unlocked is Array:
		_new_achievements_for_modal = unlocked
	else:
		_new_achievements_for_modal = []


func _on_action_error(message: String) -> void:
	var text := "操作失败：" + message
	if _modal_error_label != null and is_instance_valid(_modal_error_label):
		_modal_error_label.text = message
	_notice_text = text
	_notice_until_ms = Time.get_ticks_msec() + 4500
	_notice_is_error = true
	if _modal_kind == "":
		_render_action_panel()


func _on_leave_pressed() -> void:
	Net.leave_session()
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")


func _render_all() -> void:
	if _view.is_empty():
		return
	_render_top_bar()
	_render_players()
	_render_market()
	_prepare_hand()
	_render_hand()
	_render_action_panel()
	_render_log()
	_update_modals()


func _render_top_bar() -> void:
	_round_label.text = "第 %d / %d 轮" % [int(_view.get("round", 0)), int(_view.get("total_rounds", 0))]
	_phase_label.text = PHASE_NAMES.get(_phase(), _phase())
	var sheriff := int(_view.get("sheriff", -1))
	_sheriff_label.text = "关长：" + _player_name(sheriff)
	var option_parts: Array = []
	if bool(_options().get("use_royal_goods", false)):
		option_parts.append("皇家货物")
	if int(_options().get("hand_size", 6)) == 7:
		option_parts.append("七张手牌")
	if int(_options().get("remove_random", 0)) > 0:
		option_parts.append("随机移除 10 张")
	_options_label.text = "可选：" + " · ".join(option_parts)
	_options_label.visible = not option_parts.is_empty()
	var me := _local_player()
	_local_label.text = "你：%s   金币 %d" % [str(me.get("name", "玩家")), int(me.get("gold", 0))]
	if _pause_button != null:
		_pause_button.visible = Net.is_host and _phase() != "game_over"
		_pause_button.text = "继续游戏" if Net.is_manual_pause_active() else "暂停游戏"
		_pause_button.disabled = bool(_net_meta().get("paused", false)) and not Net.is_manual_pause_active()


func _player_is_active(player_index: int, phase: String) -> bool:
	var sheriff := int(_view.get("sheriff", -1))
	match phase:
		"market":
			return int(_view.get("market", {}).get("current", -1)) == player_index
		"load":
			var players: Array = _view.get("players", [])
			return player_index != sheriff and player_index < players.size() and not bool(players[player_index].get("bag_locked", true))
		"declaration":
			return int(_view.get("declaration", {}).get("current", -1)) == player_index
		"inspection":
			var target := int(_view.get("inspection", {}).get("target", -1))
			return player_index == sheriff or player_index == target
		"round_end":
			return player_index == sheriff
	return false


func _player_status(player: Dictionary, player_index: int, phase: String) -> Array:
	var resolved := bool(player.get("resolved", false))
	var passed := bool(player.get("passed", false))
	var bag_locked := bool(player.get("bag_locked", false))
	var target := int(_view.get("inspection", {}).get("target", -1))
	var status := ""
	var color := Kit.MUTED
	if phase == "game_over":
		status = "已结算"
		color = Kit.MUTED
	elif resolved:
		status = "已放行" if passed else "已检查"
		color = Kit.GREEN if passed else Kit.RED
	elif phase == "inspection" and target == player_index:
		status = "正在与关长交涉"
		color = Kit.GOLD_BRIGHT
	elif bag_locked:
		status = "已装袋"
		color = Kit.PARCHMENT
	elif phase in ["load", "declaration", "inspection"]:
		status = "未装袋"
		color = Kit.MUTED
	else:
		status = "—"
		color = Kit.MUTED
	var declaration: Variant = player.get("declaration")
	if declaration is Dictionary:
		var goods := int(declaration.get("goods", 0))
		var count := int(declaration.get("count", 0))
		var goods_name: String = Kit.CARD_NAMES_CN[goods] if goods >= 0 and goods < Kit.CARD_NAMES_CN.size() else "?"
		var declaration_text := "申报 %s×%d" % [goods_name, count]
		if status == "—" or status.is_empty():
			status = declaration_text
		else:
			status += " · " + declaration_text
		if not resolved and color == Kit.MUTED:
			color = Kit.PARCHMENT
	return [status, color]


func _render_players() -> void:
	Kit.clear_children(_players_row)
	var players: Array = _view.get("players", [])
	var phase := _phase()
	var sheriff := int(_view.get("sheriff", -1))
	var winners: Array = []
	if phase == "game_over":
		var game_over: Dictionary = _view.get("game_over", {})
		winners = game_over.get("winners", [])
	for index in range(players.size()):
		var player: Dictionary = players[index]
		var active := _player_is_active(index, phase)
		var is_me := index == _my_index
		var border := Color("#4b3824")
		var border_width := 1
		if active:
			border = Kit.GOLD_BRIGHT
			border_width = 2
		elif is_me:
			border = Kit.GOLD_DIM
			border_width = 2
		if phase == "game_over" and winners.has(index):
			border = Kit.GOLD_BRIGHT
			border_width = 2
		var panel := Kit.make_panel(Kit.flat_style(
			Color(0.105, 0.076, 0.049, 0.94), border, border_width, 10, 10, 8))
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.custom_minimum_size = Vector2(0, 144)
		_players_row.add_child(panel)
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		panel.add_child(box)

		var header := HBoxContainer.new()
		header.add_theme_constant_override("separation", 6)
		box.add_child(header)
		var name_label := Kit.make_label(str(player.get("name", "玩家")), 19, Kit.GOLD_BRIGHT if active else Kit.TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.clip_text = true
		header.add_child(name_label)
		if index == sheriff:
			header.add_child(Kit.make_label("关长", 13, Kit.GOLD_BRIGHT))
		if is_me:
			header.add_child(Kit.make_label("你", 13, Kit.BLUE))
		if phase == "game_over" and winners.has(index):
			header.add_child(Kit.make_label("胜者", 13, Kit.GREEN))

		var gold_label := Kit.make_label("金币 %d" % int(player.get("gold", 0)), 15, Kit.GOLD)
		box.add_child(gold_label)
		var legal: Array = player.get("legal", [])
		box.add_child(Kit.make_label(Kit.legal_counts_text(legal), 14, Kit.PARCHMENT, true))
		var contra := int(player.get("contraband_count", 0))
		var contra_label := Kit.make_label("违禁品 ×%d" % contra, 14, Kit.RED if contra > 0 else Kit.MUTED)
		box.add_child(contra_label)
		var status_info := _player_status(player, index, phase)
		box.add_child(Kit.make_label(str(status_info[0]), 14, status_info[1], true))
		if phase == "game_over":
			var revealed: Variant = player.get("stand")
			if revealed is Array:
				panel.tooltip_text = "已公开的货物：" + Kit.card_counts_text(revealed)
		elif is_me:
			var contraband: Variant = player.get("contraband")
			if contraband is Array and contra > 0:
				panel.tooltip_text = "你的违禁品：" + Kit.card_counts_text(contraband)


func _make_pile_widget(title: String, top_card: int, count: int, empty: bool, is_deck: bool) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var title_label := Kit.make_label(title, 14, Kit.GOLD)
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title_label)
	if empty:
		var placeholder := Kit.make_panel(Kit.flat_style(Color(0.045, 0.032, 0.021, 0.8), Color("#3c2c1b"), 1, 6, 4, 4))
		placeholder.custom_minimum_size = Vector2(76, 106)
		var empty_label := Kit.make_label("空", 18, Kit.MUTED)
		empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		placeholder.add_child(empty_label)
		box.add_child(placeholder)
	else:
		var image := Kit.make_card_image(top_card, Vector2(76, 106), is_deck)
		box.add_child(image)
	var count_label := Kit.make_label("牌堆 · %d 张" % count if is_deck else "共 %d 张" % count, 13, Kit.MUTED)
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(count_label)
	return box


func _render_market() -> void:
	Kit.clear_children(_market_row)
	var piles: Array = _view.get("discard_piles", [])
	var deck_count := int(_view.get("deck_count", 0))
	_market_row.add_child(_make_pile_widget("牌堆", 0, deck_count, deck_count <= 0, true))
	for pile_index in range(2):
		var pile: Array = piles[pile_index] if pile_index < piles.size() else []
		var top := -1
		if not pile.is_empty():
			top = int(pile[0])
		var widget := _make_pile_widget("左弃牌堆" if pile_index == 0 else "右弃牌堆", top, pile.size(), top < 0, false)
		if not pile.is_empty():
			widget.tooltip_text = _pile_tooltip(pile)
			widget.mouse_filter = Control.MOUSE_FILTER_STOP
		_market_row.add_child(widget)


func _pile_tooltip(pile: Array) -> String:
	var parts: Array = []
	var index := 0
	while index < pile.size():
		var card_type := int(pile[index])
		var count := 1
		while index + count < pile.size() and int(pile[index + count]) == card_type:
			count += 1
		var name: String = Kit.CARD_NAMES_CN[card_type] if card_type >= 0 and card_type < Kit.CARD_NAMES_CN.size() else "?"
		parts.append("%s×%d" % [name, count])
		index += count
	return "自顶向下：" + "、".join(parts)


func _prepare_hand() -> void:
	var me := _local_player()
	var hand: Array = me.get("hand", [])
	_hand_types.clear()
	if hand is Array:
		for card_type in range(mini(hand.size(), Kit.CARD_IDS.size())):
			for _copy in range(int(hand[card_type])):
				_hand_types.append(card_type)
	var signature := "%s|%s|%s" % [str(hand), _view.get("phase", ""), _my_index]
	if signature != _last_hand_signature:
		_last_hand_signature = signature
		_selected_hand_indices.clear()
	else:
		var kept: Array = []
		for index in _selected_hand_indices:
			if int(index) >= 0 and int(index) < _hand_types.size():
				kept.append(int(index))
		_selected_hand_indices = kept


func _can_select_hand() -> bool:
	if _view.is_empty():
		return false
	if bool(_net_meta().get("paused", false)) or Net.is_reconnecting():
		return false
	var me := _local_player()
	var phase := _phase()
	if phase == "market":
		return int(_view.get("market", {}).get("current", -1)) == _my_index
	if phase == "load":
		return _my_index != int(_view.get("sheriff", -1)) and not bool(me.get("bag_locked", true))
	return false


func _selected_counts() -> Array:
	var counts := Kit.empty_counts()
	for index in _selected_hand_indices:
		if int(index) >= 0 and int(index) < _hand_types.size():
			counts[int(_hand_types[int(index)])] += 1
	return counts


func _selected_total() -> int:
	var total := 0
	for count in _selected_counts():
		total += int(count)
	return total


func _on_hand_card_clicked(index: int) -> void:
	if not _can_select_hand():
		return
	if _selected_hand_indices.has(index):
		_selected_hand_indices.erase(index)
	elif _selected_hand_indices.size() < 5:
		_selected_hand_indices.append(index)
	else:
		_set_action_notice("最多只能选择 5 张手牌。", true)
	_selected_hand_indices.sort()
	_render_hand()
	_render_action_panel()


func _render_hand() -> void:
	Kit.clear_children(_hand_row)
	var selectable := _can_select_hand()
	var chosen := _selected_hand_indices.size()
	if _hand_types.is_empty():
		_hand_header.text = "你的手牌"
		_hand_row.add_child(Kit.make_label("没有手牌", 16, Kit.MUTED))
		return
	if selectable:
		_hand_header.text = "你的手牌（上限 %d）· 点击选择（已选 %d / 5）" % [_hand_limit(), chosen]
	else:
		_hand_header.text = "你的手牌"
	for index in range(_hand_types.size()):
		var card_type := int(_hand_types[index])
		var selected := _selected_hand_indices.has(index)
		var can_click := selectable and (selected or chosen < 5)
		var button := Kit.make_hand_card_button(card_type, Vector2(108, 151), selected, can_click)
		if can_click:
			button.pressed.connect(_on_hand_card_clicked.bind(index))
		_hand_row.add_child(button)


func _render_log() -> void:
	var names: Array = []
	for player in _view.get("players", []):
		names.append(str(player.get("name", "玩家")))
	var events: Array = _view.get("log", [])
	_log_text.text = LogFormatter.build_log(events, names)
	call_deferred("_scroll_log_to_bottom")


func _scroll_log_to_bottom() -> void:
	if is_instance_valid(_log_scroll):
		_log_scroll.scroll_vertical = int(_log_scroll.get_v_scroll_bar().max_value)


func _set_action_notice(text: String, is_error: bool = true) -> void:
	_notice_text = text
	_notice_until_ms = Time.get_ticks_msec() + 3500
	_notice_is_error = is_error
	if _modal_kind == "":
		_render_action_panel()


func _send_action(action: Dictionary) -> void:
	Net.submit_action(action)


func _render_action_panel() -> void:
	if _action_box == null or _view.is_empty():
		return
	Kit.clear_children(_action_box)
	_action_scroll.scroll_vertical = 0
	_market_left_spin = null
	_market_right_spin = null
	_market_pile_option = null
	_declare_option = null
	_inspect_pile_option = null
	var phase := _phase()
	if bool(_net_meta().get("paused", false)):
		_action_box.add_child(Kit.make_title("游戏已暂停", 26, Kit.GOLD_BRIGHT))
		var pause_reason := str(_net_meta().get("pause_reason", ""))
		if pause_reason.is_empty():
			pause_reason = "等待房主继续游戏"
		_action_box.add_child(Kit.make_label(pause_reason, 19, Kit.TEXT, true))
		if Net.is_host:
			_action_box.add_child(Kit.make_label("点击顶部“继续游戏”恢复；也可以离开牌桌。连接断开的玩家回来前，游戏会保持暂停。", 15, Kit.MUTED, true))
		else:
			_action_box.add_child(Kit.make_label("等待房主继续游戏…", 15, Kit.MUTED, true))
		return
	if Time.get_ticks_msec() < _notice_until_ms and not _notice_text.is_empty():
		_action_box.add_child(Kit.make_label(_notice_text, 15, Kit.RED if _notice_is_error else Kit.GOLD_BRIGHT, true))
	_action_box.add_child(Kit.make_title(PHASE_NAMES.get(phase, phase), 26, Kit.GOLD_BRIGHT))
	_action_box.add_child(Kit.make_label(PHASE_HINTS.get(phase, ""), 15, Kit.MUTED, true))
	match phase:
		"market":
			_build_market_panel()
		"load":
			_build_load_panel()
		"declaration":
			_build_declaration_panel()
		"inspection":
			_build_inspection_panel()
		"round_end":
			_build_round_end_panel()
		"game_over":
			_action_box.add_child(Kit.make_label("本局已结束，等待下一局或返回主菜单。", 17, Kit.TEXT, true))


func _submit_market(skip: bool) -> void:
	if skip:
		_send_action({
			"type": "market",
			"set_aside": Kit.empty_counts(),
			"take_pile_0": 0,
			"take_pile_1": 0,
			"discard_pile": 0,
		})
		return
	var counts := _selected_counts()
	var total := _selected_total()
	if total < 1 or total > 5:
		_set_action_notice("请先选择 1–5 张要弃掉的手牌。")
		return
	if _market_left_spin == null or _market_right_spin == null or _market_pile_option == null:
		return
	var take_left := int(_market_left_spin.value)
	var take_right := int(_market_right_spin.value)
	if take_left + take_right > total:
		_set_action_notice("从弃牌堆拿的牌不能超过你弃掉的数量。")
		return
	_send_action({
		"type": "market",
		"set_aside": counts,
		"take_pile_0": take_left,
		"take_pile_1": take_right,
		"discard_pile": _market_pile_option.selected,
	})


func _build_market_panel() -> void:
	var current := int(_view.get("market", {}).get("current", -1))
	if current != _my_index:
		var waiting_text := "等待 %s 换牌…" % _player_name(current) if current >= 0 else "等待换牌…"
		_action_box.add_child(Kit.make_label(waiting_text, 18, Kit.TEXT, true))
		return
	var total := _selected_total()
	var counts := _selected_counts()
	var summary := "已选择 %d 张：%s" % [total, Kit.card_counts_text(counts)] if total > 0 else "还没有选择要弃掉的手牌。"
	_action_box.add_child(Kit.make_label(summary, 16, Kit.TEXT, true))
	var piles: Array = _view.get("discard_piles", [])
	var pile_0: Array = piles[0] if piles.size() > 0 else []
	var pile_1: Array = piles[1] if piles.size() > 1 else []
	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 10)
	_action_box.add_child(controls)
	controls.add_child(Kit.make_label("从弃牌堆拿：", 16, Kit.MUTED))
	controls.add_child(Kit.make_label("左", 16, Kit.PARCHMENT))
	_market_left_spin = SpinBox.new()
	_market_left_spin.min_value = 0
	_market_left_spin.max_value = mini(total, pile_0.size())
	_market_left_spin.value = 0
	_market_left_spin.step = 1
	_market_left_spin.custom_minimum_size = Vector2(68, 0)
	controls.add_child(_market_left_spin)
	controls.add_child(Kit.make_label("右", 16, Kit.PARCHMENT))
	_market_right_spin = SpinBox.new()
	_market_right_spin.min_value = 0
	_market_right_spin.max_value = mini(total, pile_1.size())
	_market_right_spin.value = 0
	_market_right_spin.step = 1
	_market_right_spin.custom_minimum_size = Vector2(68, 0)
	controls.add_child(_market_right_spin)
	controls.add_child(Kit.make_label("剩余的从牌堆补", 14, Kit.MUTED))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_action_box.add_child(row)
	row.add_child(Kit.make_label("弃掉的牌放到：", 16, Kit.MUTED))
	_market_pile_option = OptionButton.new()
	_market_pile_option.add_item("左弃牌堆")
	_market_pile_option.add_item("右弃牌堆")
	_market_pile_option.custom_minimum_size = Vector2(150, 0)
	row.add_child(_market_pile_option)
	var confirm := Kit.make_button("确认换牌", "primary")
	confirm.disabled = total <= 0
	row.add_child(confirm)
	confirm.pressed.connect(_submit_market.bind(false))
	var skip := Kit.make_button("跳过换牌", "ghost")
	row.add_child(skip)
	skip.pressed.connect(_submit_market.bind(true))


func _submit_load() -> void:
	var total := _selected_total()
	if total < 1 or total > 5:
		_set_action_notice("请选择 1–5 张手牌装入袋子。")
		return
	_send_action({"type": "load_bag", "cards": _selected_counts()})


func _build_load_panel() -> void:
	var me := _local_player()
	var sheriff := int(_view.get("sheriff", -1))
	if _my_index == sheriff:
		_action_box.add_child(Kit.make_label("你是关长，本阶段等待商人们装袋。", 18, Kit.TEXT, true))
		_action_box.add_child(Kit.make_label(_load_progress_text(), 15, Kit.MUTED))
		return
	if bool(me.get("bag_locked", false)):
		_action_box.add_child(Kit.make_label("你的袋子已经封好，等待其他商人。", 18, Kit.TEXT, true))
		_action_box.add_child(Kit.make_label("你的袋中（仅你可见）：" + Kit.card_counts_text(me.get("bag", [])), 15, Kit.PARCHMENT, true))
		_action_box.add_child(Kit.make_label(_load_progress_text(), 15, Kit.MUTED))
		return
	var total := _selected_total()
	_action_box.add_child(Kit.make_label("已选择 %d 张（需要 1–5 张）。" % total, 17, Kit.TEXT))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_action_box.add_child(row)
	var seal := Kit.make_button("封袋", "primary")
	seal.disabled = total < 1 or total > 5
	row.add_child(seal)
	seal.pressed.connect(_submit_load)
	_action_box.add_child(Kit.make_label("封袋后不能更改，也不能把袋中内容给其他人看。", 14, Kit.MUTED, true))
	_action_box.add_child(Kit.make_label(_load_progress_text(), 15, Kit.MUTED))


func _load_progress_text() -> String:
	var players: Array = _view.get("players", [])
	var sheriff := int(_view.get("sheriff", -1))
	var locked := 0
	var merchants := 0
	for index in range(players.size()):
		if index == sheriff:
			continue
		merchants += 1
		if bool(players[index].get("bag_locked", false)):
			locked += 1
	return "已装袋：%d / %d 位商人" % [locked, merchants]


func _submit_declare() -> void:
	if _declare_option == null:
		return
	var me := _local_player()
	_send_action({
		"type": "declare",
		"goods": _declare_option.selected,
		"count": int(me.get("bag_count", 0)),
	})


func _build_declaration_panel() -> void:
	var me := _local_player()
	var current := int(_view.get("declaration", {}).get("current", -1))
	if current != _my_index:
		var waiting_text := "等待 %s 申报…" % _player_name(current) if current >= 0 else "等待申报…"
		_action_box.add_child(Kit.make_label(waiting_text, 18, Kit.TEXT, true))
		if _my_index != int(_view.get("sheriff", -1)):
			_action_box.add_child(Kit.make_label("你的袋中（仅你可见）：" + Kit.card_counts_text(me.get("bag", [])), 15, Kit.PARCHMENT, true))
		return
	_action_box.add_child(Kit.make_label("你的袋中实际有（仅你可见）：" + Kit.card_counts_text(me.get("bag", [])), 16, Kit.PARCHMENT, true))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_action_box.add_child(row)
	row.add_child(Kit.make_label("申报为：", 17, Kit.TEXT))
	_declare_option = OptionButton.new()
	for index in range(4):
		_declare_option.add_item(Kit.CARD_NAMES_CN[index])
	_declare_option.custom_minimum_size = Vector2(150, 0)
	row.add_child(_declare_option)
	row.add_child(Kit.make_label("× %d" % int(me.get("bag_count", 0)), 17, Kit.GOLD))
	var button := Kit.make_button("向关长申报", "primary")
	row.add_child(button)
	button.pressed.connect(_submit_declare)
	_action_box.add_child(Kit.make_label("只能申报合法货物，数量必须等于袋中卡片数；货物种类可以撒谎。", 14, Kit.MUTED, true))


func _offer_summary(offer: Variant) -> String:
	if not (offer is Dictionary) or not bool((offer as Dictionary).get("active", false)):
		return "暂无正式报价"
	var parts: Array = []
	var gold := int(offer.get("gold", 0))
	if gold > 0:
		parts.append("金币 %d" % gold)
	var stand_goods: Variant = offer.get("stand_goods", [])
	if _counts_total(stand_goods) > 0:
		parts.append("货架 " + Kit.card_counts_text(stand_goods))
	var bag_goods: Variant = offer.get("bag_goods", [])
	if _counts_total(bag_goods) > 0:
		parts.append("承诺袋中 " + Kit.card_counts_text(bag_goods))
	if parts.is_empty():
		return "一笔空报价"
	return "；".join(parts)


func _counts_total(counts: Variant) -> int:
	if not (counts is Array):
		return 0
	var total := 0
	for count in counts:
		total += int(count)
	return total


func _send_select_target(target: int) -> void:
	_send_action({"type": "select_target", "target": target})


func _send_inspect() -> void:
	var pile := 0
	if _inspect_pile_option != null:
		pile = _inspect_pile_option.selected
	_send_action({"type": "inspect", "discard_pile": pile})


func _withdraw_offer() -> void:
	_send_action({
		"type": "offer",
		"gold": 0,
		"stand_goods": Kit.empty_counts(),
		"bag_goods": Kit.empty_counts(),
	})


func _open_offer_clicked() -> void:
	_offer_dialog_requested = true
	_update_modals()


func _build_inspection_panel() -> void:
	var sheriff := int(_view.get("sheriff", -1))
	var inspection: Dictionary = _view.get("inspection", {})
	var target := int(inspection.get("target", -1))
	var unresolved: Array = inspection.get("unresolved", [])
	var offer: Variant = inspection.get("offer")
	var players: Array = _view.get("players", [])
	if _my_index == sheriff:
		if target < 0:
			_action_box.add_child(Kit.make_label("选择一个袋子开始处理。你可以接受贿赂直接放行、直接放行，或开袋检查。", 17, Kit.TEXT, true))
			if unresolved.is_empty():
				_action_box.add_child(Kit.make_label("所有袋子都已处理完毕。", 16, Kit.MUTED))
				return
			for index in unresolved:
				var merchant_index := int(index)
				if merchant_index < 0 or merchant_index >= players.size():
					continue
				var button := Kit.make_button(_bag_button_text(merchant_index), "normal")
				button.alignment = HORIZONTAL_ALIGNMENT_LEFT
				_action_box.add_child(button)
				button.pressed.connect(_send_select_target.bind(merchant_index))
			return
		_action_box.add_child(Kit.make_label(_negotiation_target_text(target), 18, Kit.GOLD_BRIGHT, true))
		_action_box.add_child(Kit.make_label("当前正式报价：" + _offer_summary(offer), 17, Kit.TEXT, true))
		var pile_row := HBoxContainer.new()
		pile_row.add_theme_constant_override("separation", 10)
		_action_box.add_child(pile_row)
		pile_row.add_child(Kit.make_label("开袋后没收的货物放入：", 15, Kit.MUTED))
		_inspect_pile_option = OptionButton.new()
		_inspect_pile_option.add_item("左弃牌堆")
		_inspect_pile_option.add_item("右弃牌堆")
		_inspect_pile_option.custom_minimum_size = Vector2(150, 0)
		pile_row.add_child(_inspect_pile_option)
		var buttons := HBoxContainer.new()
		buttons.add_theme_constant_override("separation", 10)
		_action_box.add_child(buttons)
		var accept := Kit.make_button("接受贿赂并放行", "primary")
		accept.disabled = not (offer is Dictionary and bool(offer.get("active", false)))
		buttons.add_child(accept)
		accept.pressed.connect(func() -> void: _send_action({"type": "accept_offer"}))
		var inspect := Kit.make_button("开袋检查", "danger")
		buttons.add_child(inspect)
		inspect.pressed.connect(_send_inspect)
		var pass_button := Kit.make_button("放行不检查")
		buttons.add_child(pass_button)
		pass_button.pressed.connect(func() -> void: _send_action({"type": "pass"}))
		var cancel := Kit.make_button("取消选择", "ghost")
		buttons.add_child(cancel)
		cancel.pressed.connect(func() -> void: _send_action({"type": "cancel_target"}))
		_action_box.add_child(Kit.make_label("接受贿赂会立即放行，不再开袋；撤销选择不会改变任何袋子。", 14, Kit.MUTED, true))
		return
	if target == _my_index:
		_action_box.add_child(Kit.make_label("关长正在处理你的袋子。", 18, Kit.GOLD_BRIGHT, true))
		_action_box.add_child(Kit.make_label("你的袋中（仅你可见）：" + Kit.card_counts_text(_local_player().get("bag", [])), 15, Kit.PARCHMENT, true))
		_action_box.add_child(Kit.make_label("当前正式报价：" + _offer_summary(offer), 16, Kit.TEXT, true))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		_action_box.add_child(row)
		var offer_button := Kit.make_button("出价 / 修改报价", "primary")
		row.add_child(offer_button)
		offer_button.pressed.connect(_open_offer_clicked)
		var withdraw := Kit.make_button("撤回报价", "ghost")
		withdraw.disabled = not (offer is Dictionary and bool(offer.get("active", false)))
		row.add_child(withdraw)
		withdraw.pressed.connect(_withdraw_offer)
		_action_box.add_child(Kit.make_label("正式报价会公开显示。你可以用语音吹牛、威胁或砍价；关长可以随时接受、放行或开袋。", 14, Kit.MUTED, true))
		return
	if target >= 0:
		_action_box.add_child(Kit.make_label("关长正在与 %s 交涉…" % _player_name(target), 18, Kit.TEXT, true))
		_action_box.add_child(Kit.make_label("当前正式报价：" + _offer_summary(offer), 16, Kit.MUTED, true))
	else:
		_action_box.add_child(Kit.make_label("等待关长选择要处理的袋子…", 18, Kit.TEXT, true))


func _bag_button_text(merchant: int) -> String:
	var players: Array = _view.get("players", [])
	if merchant < 0 or merchant >= players.size():
		return "处理袋子"
	var player: Dictionary = players[merchant]
	var declaration: Variant = player.get("declaration")
	var info := "未申报"
	if declaration is Dictionary:
		var goods := int(declaration.get("goods", 0))
		var count := int(declaration.get("count", 0))
		var goods_name: String = Kit.CARD_NAMES_CN[goods] if goods >= 0 and goods < Kit.CARD_NAMES_CN.size() else "?"
		info = "%s ×%d" % [goods_name, count]
	return "处理 %s 的袋子（申报：%s）" % [str(player.get("name", "玩家")), info]


func _negotiation_target_text(target: int) -> String:
	if target < 0:
		return ""
	var players: Array = _view.get("players", [])
	if target >= players.size():
		return ""
	var player: Dictionary = players[target]
	var declaration: Variant = player.get("declaration")
	var info := "未申报"
	if declaration is Dictionary:
		var goods := int(declaration.get("goods", 0))
		var count := int(declaration.get("count", 0))
		var goods_name: String = Kit.CARD_NAMES_CN[goods] if goods >= 0 and goods < Kit.CARD_NAMES_CN.size() else "?"
		info = "申报 %s ×%d" % [goods_name, count]
	return "正在处理 %s 的袋子（%s）。" % [str(player.get("name", "玩家")), info]


func _build_round_end_panel() -> void:
	var sheriff := int(_view.get("sheriff", -1))
	var is_last := int(_view.get("round", 0)) >= int(_view.get("total_rounds", 0))
	if _my_index == sheriff:
		_action_box.add_child(Kit.make_label("所有袋子都处理完毕了。", 18, Kit.TEXT, true))
		var button := Kit.make_button("结束并结算" if is_last else "结束本轮", "primary")
		button.custom_minimum_size = Vector2(220, 44)
		_action_box.add_child(button)
		button.pressed.connect(func() -> void: _send_action({"type": "end_round"}))
		_action_box.add_child(Kit.make_label("结束后所有玩家补牌到 %d 张，关长标记传给左手边的玩家。" % _hand_limit(), 14, Kit.MUTED, true))
	else:
		_action_box.add_child(Kit.make_label("等待关长 %s 结束本轮…" % _player_name(sheriff), 18, Kit.TEXT, true))


# ---------------------------------------------------------------------------
# Modal dialogs
# ---------------------------------------------------------------------------

func _update_modals() -> void:
	if _overlay == null:
		return
	if bool(_net_meta().get("paused", false)):
		_offer_dialog_requested = false
		if not _modal_kind.is_empty():
			_close_modal()
		return
	var phase := _phase()
	var inspection: Dictionary = _view.get("inspection", {})
	var target := int(inspection.get("target", -1))
	if _offer_dialog_requested and (phase != "inspection" or target != _my_index):
		_offer_dialog_requested = false
	var desired := ""
	var signature := ""
	var pending: Variant = _view.get("pending")
	if phase == "game_over":
		desired = "game_over"
	elif pending is Dictionary:
		desired = "payment"
		signature = "%s|%s" % [str(_my_index), JSON.stringify(pending)]
	elif _offer_dialog_requested:
		desired = "offer"

	if desired.is_empty():
		if not _modal_kind.is_empty():
			_close_modal()
		return
	if desired == _modal_kind:
		if desired == "payment" and signature != _modal_signature:
			_close_modal()
			_modal_kind = "payment"
			_modal_signature = signature
			_open_payment_modal()
		return
	_close_modal()
	_modal_kind = desired
	_modal_signature = signature
	match desired:
		"game_over":
			_open_game_over_modal()
		"payment":
			_open_payment_modal()
		"offer":
			_open_offer_modal()


func _close_modal() -> void:
	if _overlay == null:
		return
	for child in _overlay.get_children():
		_overlay.remove_child(child)
		child.queue_free()
	_overlay.visible = false
	_modal_kind = ""
	_modal_signature = ""
	_modal_error_label = null
	_offer_gold_spin = null
	_offer_stand_spins.clear()
	_offer_bag_spins.clear()
	_offer_bag_count_label = null
	_pay_spins.clear()
	_pay_summary_label = null
	_pay_confirm_button = null


func _create_modal(width: int, title: String, subtitle: String = "") -> VBoxContainer:
	if _overlay == null:
		return null
	for child in _overlay.get_children():
		_overlay.remove_child(child)
		child.queue_free()
	_modal_error_label = null
	_overlay.visible = true
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.014, 0.009, 0.74)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_overlay.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := Kit.make_panel(Kit.flat_style(Color(0.095, 0.068, 0.045, 0.985), Color("#8a693f"), 2, 14, 24, 20))
	panel.custom_minimum_size = Vector2(width, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	panel.add_child(outer)
	outer.add_child(Kit.make_title(title, 32, Kit.GOLD_BRIGHT))
	if not subtitle.is_empty():
		outer.add_child(Kit.make_label(subtitle, 16, Kit.MUTED, true))
	return outer


func _modal_end(outer: VBoxContainer, buttons: HBoxContainer) -> void:
	_modal_error_label = Kit.make_label("", 15, Kit.RED, true)
	_modal_error_label.custom_minimum_size = Vector2(0, 22)
	outer.add_child(_modal_error_label)
	outer.add_child(buttons)


func _set_modal_error(text: String) -> void:
	if _modal_error_label != null and is_instance_valid(_modal_error_label):
		_modal_error_label.text = text
		_modal_error_label.add_theme_color_override("font_color", Kit.RED)


func _reason_text(reason: String) -> String:
	match reason:
		"inspection_fine":
			return "检查罚款"
		"sheriff_compensation":
			return "错误检查的赔偿"
		_:
			return reason


func _open_game_over_modal() -> void:
	var game_over: Dictionary = _view.get("game_over", {})
	var scoreboard: Array = game_over.get("scoreboard", [])
	var winners: Array = game_over.get("winners", [])
	var winner_names: Array = []
	for winner in winners:
		winner_names.append(_player_name(int(winner)))
	var subtitle := "胜者：" + "、".join(winner_names) + "。" if not winner_names.is_empty() else "本局结束。"
	var outer := _create_modal(900, "游戏结束", subtitle)
	if outer == null:
		return

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	outer.add_child(header)
	var widths := [54, 0, 86, 86, 86, 96]
	var titles := ["名次", "玩家", "金币", "货物", "奖励", "总分"]
	for index in range(titles.size()):
		var label := Kit.make_label(titles[index], 15, Kit.MUTED)
		if index == 1:
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			label.custom_minimum_size = Vector2(widths[index], 0)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if index >= 2 else HORIZONTAL_ALIGNMENT_LEFT
		header.add_child(label)

	for row in scoreboard:
		if not (row is Dictionary):
			continue
		var player_index := int(row.get("player", -1))
		var is_winner := winners.has(player_index)
		var row_panel := Kit.make_panel(Kit.flat_style(
			Color(0.20, 0.145, 0.075, 0.95) if is_winner else Color(0.12, 0.086, 0.055, 0.92),
			Kit.GOLD if is_winner else Color("#3d2d1d"), 2 if is_winner else 1, 7, 10, 5))
		outer.add_child(row_panel)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		row_panel.add_child(line)
		var rank_label := Kit.make_label(str(int(row.get("rank", 0))), 17, Kit.GOLD_BRIGHT if is_winner else Kit.TEXT)
		rank_label.custom_minimum_size = Vector2(widths[0], 0)
		line.add_child(rank_label)
		var player_cell := VBoxContainer.new()
		player_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		player_cell.add_theme_constant_override("separation", 0)
		line.add_child(player_cell)
		var name_label := Kit.make_label(_player_name(player_index), 18, Kit.GOLD_BRIGHT if is_winner else Kit.TEXT)
		player_cell.add_child(name_label)
		var goods_label := Kit.make_label("货物：" + Kit.card_counts_text(row.get("stand", [])), 13, Kit.MUTED, true)
		player_cell.add_child(goods_label)
		var bonus_text := _bonus_detail_text(row)
		if not bonus_text.is_empty():
			var bonus_label := Kit.make_label(bonus_text, 13, Kit.GOLD_DIM, true)
			player_cell.add_child(bonus_label)
		var values := [
			int(row.get("gold", 0)),
			int(row.get("goods_value", 0)),
			int(row.get("bonus", 0)),
			int(row.get("total", 0)),
		]
		for index in range(values.size()):
			var label := Kit.make_label(str(values[index]), 17, Kit.GOLD_BRIGHT if index == 3 else Kit.TEXT)
			label.custom_minimum_size = Vector2(widths[index + 2], 0)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			line.add_child(label)
	if not _new_achievements_for_modal.is_empty():
		var unlocked_names: Array = []
		for entry in _new_achievements_for_modal:
			if entry is Dictionary:
				unlocked_names.append(str(entry.get("title", entry.get("name", entry.get("id", "成就")))))
			else:
				unlocked_names.append(str(entry))
		outer.add_child(Kit.make_label("新成就解锁：" + " · ".join(unlocked_names), 14, Kit.GOLD_BRIGHT, true))
	var finish_note := "平手时依次比较合法货物数量、违禁品数量。"
	if bool(_options().get("use_royal_goods", false)):
		finish_note += " 奖励明细中的国王/王后奖励已计入 Royal Goods 的“计为”折算。"
	outer.add_child(Kit.make_label(finish_note, 14, Kit.MUTED, true))

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	if Net.is_host:
		var restart := Kit.make_button("再来一局", "primary")
		restart.custom_minimum_size = Vector2(180, 44)
		buttons.add_child(restart)
		restart.pressed.connect(func() -> void:
			var error := Net.restart_game()
			if not error.is_empty():
				_set_modal_error(error)
			else:
				restart.disabled = true
		)
	else:
		var waiting := Kit.make_label("等待房主开始下一局…", 16, Kit.MUTED)
		waiting.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		buttons.add_child(waiting)
	var menu := Kit.make_button("返回主菜单", "ghost")
	buttons.add_child(menu)
	menu.pressed.connect(_leave_to_menu)
	var stats_button := Kit.make_button("查看战绩", "ghost")
	buttons.add_child(stats_button)
	stats_button.pressed.connect(_open_profile_overlay)
	_modal_end(outer, buttons)


func _open_profile_overlay() -> void:
	if has_node("ProfileOverlay"):
		return
	ProfileOverlay.show_overlay(self)


func _bonus_detail_text(row: Dictionary) -> String:
	if not row.has("bonuses"):
		return ""
	var bonuses: Variant = row.get("bonuses", [])
	if not (bonuses is Array) or (bonuses as Array).is_empty():
		return "奖励：无国王/王后奖励"
	var parts: Array = []
	for entry in bonuses:
		if not (entry is Dictionary):
			continue
		var goods := int(entry.get("type", -1))
		var goods_name: String = Kit.CARD_NAMES_CN[goods] if goods >= 0 and goods < Kit.CARD_NAMES_CN.size() else "?"
		var role := "国王" if str(entry.get("role", "")) == "king" else "王后"
		parts.append("%s%s +%d" % [goods_name, role, int(entry.get("amount", 0))])
	if parts.is_empty():
		return "奖励：无国王/王后奖励"
	return "奖励：" + " · ".join(parts)


func _leave_to_menu() -> void:
	Net.leave_session()
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")


func _make_goods_cell(type: int, held: int, max_value: int, value: int, spins: Dictionary, suffix: String = "") -> VBoxContainer:
	var cell := VBoxContainer.new()
	cell.custom_minimum_size = Vector2(186, 0)
	cell.add_theme_constant_override("separation", 2)
	var label_text := "%s（%d 金%s）" % [Kit.CARD_NAMES_CN[type], Kit.CARD_VALUES[type], ("，有 %d" % held) if held > 0 else suffix]
	var label := Kit.make_label(label_text, 14, Kit.GREEN if Kit.CARD_LEGAL[type] else Kit.RED)
	label.clip_text = true
	cell.add_child(label)
	var spin := SpinBox.new()
	spin.min_value = 0
	spin.max_value = max_value
	spin.value = 0
	spin.step = 1
	spin.custom_minimum_size = Vector2(120, 0)
	cell.add_child(spin)
	spins[type] = spin
	return cell


func _open_offer_modal() -> void:
	var me := _local_player()
	var sheriff := int(_view.get("sheriff", -1))
	var inspection: Dictionary = _view.get("inspection", {})
	var offer: Variant = inspection.get("offer")
	var current_offer: Dictionary = offer if offer is Dictionary else {}
	var declaration: Variant = me.get("declaration")
	var declared_count := 0
	var declaration_text := "未申报"
	if declaration is Dictionary:
		declared_count = int(declaration.get("count", 0))
		var goods := int(declaration.get("goods", 0))
		var goods_name: String = Kit.CARD_NAMES_CN[goods] if goods >= 0 and goods < Kit.CARD_NAMES_CN.size() else "?"
		declaration_text = "%s ×%d" % [goods_name, declared_count]
	var outer := _create_modal(880, "向关长出价", "关长：%s · 你的申报：%s。正式报价会公开显示，语音里可以继续谈条件。" % [_player_name(sheriff), declaration_text])
	if outer == null:
		return
	var bag_text := Kit.card_counts_text(me.get("bag", []))
	outer.add_child(Kit.make_label("你的袋中实际有（仅你可见）：" + bag_text, 15, Kit.PARCHMENT, true))

	_offer_stand_spins.clear()
	_offer_bag_spins.clear()

	var gold_row := HBoxContainer.new()
	gold_row.add_theme_constant_override("separation", 10)
	outer.add_child(gold_row)
	gold_row.add_child(Kit.make_label("金币贿赂", 17, Kit.TEXT))
	_offer_gold_spin = SpinBox.new()
	_offer_gold_spin.min_value = 0
	_offer_gold_spin.max_value = int(me.get("gold", 0))
	_offer_gold_spin.value = 0
	_offer_gold_spin.step = 1
	_offer_gold_spin.custom_minimum_size = Vector2(110, 0)
	gold_row.add_child(_offer_gold_spin)
	gold_row.add_child(Kit.make_label("你持有 %d 金币" % int(me.get("gold", 0)), 14, Kit.MUTED))
	if current_offer.get("active", false) == true:
		_offer_gold_spin.value = int(current_offer.get("gold", 0))

	outer.add_child(Kit.make_label("货架货物（实物，立即交付）", 16, Kit.GOLD))
	var stand_grid := GridContainer.new()
	stand_grid.columns = 4
	stand_grid.add_theme_constant_override("h_separation", 8)
	stand_grid.add_theme_constant_override("v_separation", 6)
	outer.add_child(stand_grid)
	var stand: Array = me.get("stand", [])
	var stand_offer: Variant = current_offer.get("stand_goods", [])
	var stand_any := false
	var active_types := _active_type_count()
	for type in range(active_types):
		var held := int(stand[type]) if type < stand.size() else 0
		if held <= 0:
			continue
		stand_any = true
		var cell := _make_goods_cell(type, held, held, 0, _offer_stand_spins)
		stand_grid.add_child(cell)
		if stand_offer is Array and type < stand_offer.size():
			_offer_stand_spins[type].set_value_no_signal(int(stand_offer[type]))
	if not stand_any:
		outer.add_child(Kit.make_label("你的货架上还没有可出的货物。", 14, Kit.MUTED))

	outer.add_child(Kit.make_label("承诺袋中货物（可以虚报；实际没有的不会支付）", 16, Kit.GOLD))
	var bag_grid := GridContainer.new()
	bag_grid.columns = 4
	bag_grid.add_theme_constant_override("h_separation", 8)
	bag_grid.add_theme_constant_override("v_separation", 6)
	outer.add_child(bag_grid)
	var bag_offer: Variant = current_offer.get("bag_goods", [])
	var bag_counts: Array = me.get("bag", [])
	for type in range(active_types):
		var held := int(bag_counts[type]) if type < bag_counts.size() else 0
		var cell := _make_goods_cell(type, held, declared_count, 0, _offer_bag_spins, "，袋中 %d" % held)
		bag_grid.add_child(cell)
		var spin: SpinBox = _offer_bag_spins[type]
		spin.value_changed.connect(_on_offer_bag_spin_changed)
		if bag_offer is Array and type < bag_offer.size():
			spin.set_value_no_signal(int(bag_offer[type]))
	_offer_bag_count_label = Kit.make_label("", 14, Kit.MUTED, true)
	outer.add_child(_offer_bag_count_label)
	_update_offer_bag_count()

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	var submit := Kit.make_button("提交报价", "primary")
	submit.custom_minimum_size = Vector2(180, 44)
	buttons.add_child(submit)
	submit.pressed.connect(_submit_offer)
	var cancel := Kit.make_button("取消", "ghost")
	buttons.add_child(cancel)
	cancel.pressed.connect(func() -> void:
		_offer_dialog_requested = false
		_close_modal()
	)
	_modal_end(outer, buttons)


func _on_offer_bag_spin_changed(_value: float) -> void:
	_update_offer_bag_count()


func _offer_bag_total() -> int:
	var total := 0
	for spin in _offer_bag_spins.values():
		total += int(spin.value)
	return total


func _update_offer_bag_count() -> void:
	if _offer_bag_count_label == null or not is_instance_valid(_offer_bag_count_label):
		return
	var me := _local_player()
	var declaration: Variant = me.get("declaration")
	var declared_count := int(declaration.get("count", 0)) if declaration is Dictionary else 0
	var total := _offer_bag_total()
	_offer_bag_count_label.text = "袋中承诺合计：%d / %d（不能超过申报数量）" % [total, declared_count]
	_offer_bag_count_label.add_theme_color_override("font_color", Kit.RED if total > declared_count else Kit.MUTED)


func _submit_offer() -> void:
	if _offer_gold_spin == null:
		return
	var me := _local_player()
	var declaration: Variant = me.get("declaration")
	var declared_count := int(declaration.get("count", 0)) if declaration is Dictionary else 0
	var stand_counts := Kit.empty_counts()
	var bag_counts := Kit.empty_counts()
	for type in range(_active_type_count()):
		if _offer_stand_spins.has(type):
			stand_counts[type] = int(_offer_stand_spins[type].value)
		if _offer_bag_spins.has(type):
			bag_counts[type] = int(_offer_bag_spins[type].value)
	var gold := int(_offer_gold_spin.value)
	if _offer_bag_total() > declared_count:
		_set_modal_error("袋中承诺的卡片总数不能超过申报数量。")
		return
	if gold <= 0 and _counts_total(stand_counts) <= 0 and _counts_total(bag_counts) <= 0:
		_set_modal_error("报价不能为空；要撤回报价请取消后点击“撤回报价”。")
		return
	_send_action({
		"type": "offer",
		"gold": gold,
		"stand_goods": stand_counts,
		"bag_goods": bag_counts,
	})
	_offer_dialog_requested = false
	_close_modal()


func _open_payment_modal() -> void:
	var pending: Variant = _view.get("pending")
	if not (pending is Dictionary):
		return
	var debtor := int(pending.get("debtor", -1))
	var creditor := int(pending.get("creditor", -1))
	var remaining := int(pending.get("remaining", 0))
	var reason := _reason_text(str(pending.get("purpose", "")))
	if debtor != _my_index:
		var outer_wait := _create_modal(620, "等待抵债", "有玩家金币不足，需要先用货架上的货物抵偿。")
		if outer_wait == null:
			return
		outer_wait.add_child(Kit.make_label(
			"%s 正在向 %s 抵偿剩余的 %d 金币（%s）。对方交出货物后，对局会继续。" % [_player_name(debtor), _player_name(creditor), remaining, reason],
			18, Kit.TEXT, true))
		_modal_end(outer_wait, HBoxContainer.new())
		return

	var me := _local_player()
	var stand: Array = me.get("stand", [])
	var legal_total := 0
	for type in range(4):
		legal_total += int(stand[type]) * int(Kit.CARD_VALUES[type])
	var outer := _create_modal(860, "金币不足，需要用货物抵债", "你已交出全部金币，还欠 %s %d 金币（%s）。" % [_player_name(creditor), remaining, reason])
	if outer == null:
		return
	outer.add_child(Kit.make_label("你的合法货物总价值：%d，欠款余额：%d。" % [legal_total, remaining], 16, Kit.TEXT, true))
	outer.add_child(Kit.make_label(
		"合法货物足够时：只能交合法货物，价值达到欠款即可，多出不找零。\n合法货物不足时：必须交出全部合法货物，再用违禁品补足；全部货物仍不足时，交出全部后差额免除。",
		14, Kit.MUTED, true))
	_pay_spins.clear()
	outer.add_child(Kit.make_label("合法货物", 16, Kit.GREEN))
	var legal_grid := GridContainer.new()
	legal_grid.columns = 4
	legal_grid.add_theme_constant_override("h_separation", 8)
	legal_grid.add_theme_constant_override("v_separation", 6)
	outer.add_child(legal_grid)
	for type in range(4):
		var held := int(stand[type]) if type < stand.size() else 0
		if held <= 0:
			continue
		var cell := _make_goods_cell(type, held, held, 0, _pay_spins)
		legal_grid.add_child(cell)
		_pay_spins[type].value_changed.connect(_on_pay_spin_changed)
	outer.add_child(Kit.make_label("违禁品", 16, Kit.RED))
	var contra_grid := GridContainer.new()
	contra_grid.columns = 4
	contra_grid.add_theme_constant_override("h_separation", 8)
	contra_grid.add_theme_constant_override("v_separation", 6)
	outer.add_child(contra_grid)
	for type in range(4, _active_type_count()):
		var held := int(stand[type]) if type < stand.size() else 0
		if held <= 0:
			continue
		var cell := _make_goods_cell(type, held, held, 1, _pay_spins)
		contra_grid.add_child(cell)
		_pay_spins[type].value_changed.connect(_on_pay_spin_changed)
	_pay_summary_label = Kit.make_label("", 15, Kit.TEXT, true)
	outer.add_child(_pay_summary_label)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	var auto_button := Kit.make_button("自动选择", "ghost")
	buttons.add_child(auto_button)
	auto_button.pressed.connect(_auto_select_pay_goods)
	_pay_confirm_button = Kit.make_button("确认抵债", "primary")
	_pay_confirm_button.custom_minimum_size = Vector2(180, 44)
	buttons.add_child(_pay_confirm_button)
	_pay_confirm_button.pressed.connect(_submit_pay_debt)
	_modal_end(outer, buttons)
	_update_pay_summary()


func _on_pay_spin_changed(_value: float) -> void:
	_update_pay_summary()


func _pay_goods_from_spins() -> Array:
	var goods := Kit.empty_counts()
	for type in range(_active_type_count()):
		if _pay_spins.has(type):
			goods[type] = int(_pay_spins[type].value)
	return goods


func _validate_pay_goods(goods: Array) -> String:
	var pending: Variant = _view.get("pending")
	if not (pending is Dictionary):
		return "没有需要支付的欠款。"
	var me := _local_player()
	var stand: Array = me.get("stand", [])
	var remaining := int(pending.get("remaining", 0))
	var legal_total_count := 0
	var legal_selected_count := 0
	var legal_total_value := 0
	var legal_selected_value := 0
	var contra_total_count := 0
	var contra_selected_count := 0
	var contra_selected_value := 0
	for type in range(_active_type_count()):
		var have := int(stand[type]) if type < stand.size() else 0
		var selected := int(goods[type])
		if selected > have:
			return "你不能交出没有的货物。"
		var value := int(Kit.CARD_VALUES[type])
		if Kit.CARD_LEGAL[type]:
			legal_total_count += have
			legal_selected_count += selected
			legal_total_value += have * value
			legal_selected_value += selected * value
		else:
			contra_total_count += have
			contra_selected_count += selected
			contra_selected_value += selected * value
	if legal_total_value >= remaining:
		if contra_selected_count > 0:
			return "你的合法货物足够抵债，不能交出违禁品。"
		if legal_selected_value < remaining:
			return "选中的合法货物价值还不够。"
	else:
		if legal_selected_count != legal_total_count:
			return "合法货物不足，必须交出全部合法货物。"
		if legal_total_value + contra_selected_value < remaining and contra_selected_count != contra_total_count:
			return "需要更多违禁品才能补足差额，或者交出全部违禁品。"
	return ""


func _update_pay_summary() -> void:
	if _pay_summary_label == null or not is_instance_valid(_pay_summary_label):
		return
	var pending: Variant = _view.get("pending")
	if not (pending is Dictionary):
		return
	var me := _local_player()
	var stand: Array = me.get("stand", [])
	var goods := _pay_goods_from_spins()
	var remaining := int(pending.get("remaining", 0))
	var legal_total_value := 0
	var legal_selected_value := 0
	var contra_selected_value := 0
	for type in range(_active_type_count()):
		var have := int(stand[type]) if type < stand.size() else 0
		if Kit.CARD_LEGAL[type]:
			legal_total_value += have * int(Kit.CARD_VALUES[type])
			legal_selected_value += int(goods[type]) * int(Kit.CARD_VALUES[type])
		else:
			contra_selected_value += int(goods[type]) * int(Kit.CARD_VALUES[type])
	var error := _validate_pay_goods(goods)
	var text := "已选货物价值：合法 %d，违禁 %d；需要抵偿 %d。" % [legal_selected_value, contra_selected_value, remaining]
	if legal_total_value >= remaining:
		text += "\n合法货物已足够：只能用合法货物。"
	else:
		text += "\n合法货物不足：必须交出全部合法货物，再用违禁品补足。"
	if not error.is_empty():
		text += "\n" + error
	_pay_summary_label.text = text
	_pay_summary_label.add_theme_color_override("font_color", Kit.RED if not error.is_empty() else Kit.TEXT)


func _auto_select_pay_goods() -> void:
	var pending: Variant = _view.get("pending")
	if not (pending is Dictionary):
		return
	var me := _local_player()
	var stand: Array = me.get("stand", [])
	var remaining := int(pending.get("remaining", 0))
	var goods := Kit.empty_counts()
	var active_types := _active_type_count()
	var legal_total_value := 0
	for type in range(4):
		legal_total_value += int(stand[type]) * int(Kit.CARD_VALUES[type])
	if legal_total_value >= remaining:
		var need := remaining
		for type in range(3, -1, -1):
			var available := int(stand[type])
			while available > 0 and need > 0:
				goods[type] += 1
				need -= int(Kit.CARD_VALUES[type])
				available -= 1
			if need <= 0:
				break
	else:
		for type in range(4):
			goods[type] = int(stand[type])
		var need := remaining - legal_total_value
		for type in range(active_types - 1, 3, -1):
			var available := int(stand[type])
			while available > 0 and need > 0:
				goods[type] += 1
				need -= int(Kit.CARD_VALUES[type])
				available -= 1
			if need <= 0:
				break
		if need > 0:
			for type in range(4, active_types):
				goods[type] = int(stand[type])
	for type in range(active_types):
		if _pay_spins.has(type):
			_pay_spins[type].set_value_no_signal(int(goods[type]))
	_update_pay_summary()


func _submit_pay_debt() -> void:
	var goods := _pay_goods_from_spins()
	var error := _validate_pay_goods(goods)
	if not error.is_empty():
		_set_modal_error(error)
		return
	_send_action({"type": "pay_debt", "goods": goods})
