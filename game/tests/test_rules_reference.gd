extends SceneTree
## Verifies the shared rules quick-reference content and overlay lifecycle.

const RulesReference = preload("res://scripts/rules_reference.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var base := RulesReference.build_bbcode({})
	var ok := true
	for needle in ["每回合五个阶段", "检查结果", "贿赂与正式报价", "金币不足时", "终局计分", "本局启用规则", "基础版规则"]:
		if not base.contains(needle):
			push_error("base rules text missing: " + needle)
			ok = false
	if base.contains("皇家货物（属于违禁品）"):
		push_error("royal goods section present without the optional rule")
		ok = false
	var royal := RulesReference.build_bbcode({
		"use_royal_goods": true, "hand_size": 7, "remove_random": 10, "turn_timeout": 60,
	})
	for needle in ["皇家货物（属于违禁品）", "七张手牌", "随机移除 10 张牌", "行动限时 60 秒", "古达奶酪", "蓝纹奶酪", "皇家公鸡"]:
		if not royal.contains(needle):
			push_error("optional-rule text missing: " + needle)
			ok = false
	var host := Control.new()
	root.add_child(host)
	var layer = RulesReference.show_overlay(host, {"use_royal_goods": true, "hand_size": 7})
	await process_frame
	if layer == null or not layer.visible:
		push_error("rules overlay was not created")
		ok = false
	else:
		var rich := layer.find_children("*", "RichTextLabel", true, false)
		if rich.is_empty() or not str(rich[0].text).contains("皇家货物"):
			push_error("rules overlay content missing royal goods")
			ok = false
		var buttons := layer.find_children("*", "Button", true, false)
		var close_button: Button = null
		for button in buttons:
			if str(button.text) == "知道了":
				close_button = button
				break
		if close_button == null:
			push_error("rules overlay close button missing")
			ok = false
		else:
			close_button.pressed.emit()
			await process_frame
			await process_frame
			if is_instance_valid(layer):
				push_error("rules overlay was not freed after close")
				ok = false
	print("RULES_REF_OK" if ok else "RULES_REF_FAILED", " base_len=", base.length(), " royal_len=", royal.length())
	quit(0 if ok else 1)
