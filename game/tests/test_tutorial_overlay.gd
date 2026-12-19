extends SceneTree
## Headless checks for the paged first-time tutorial overlay:
##   * 7-9 pages with the required topics (goal / five phases / inspection /
##     offers / debt / scoring & Royal / controls)
##   * next / previous navigation, page counter, dots and last-page CTA
##   * closing via 跳过, 关闭, 开始游戏 and Esc calls on_close exactly once
##   * first-run helpers persist to a TEMP seen file which is cleaned up
## Run: Godot_v4.8-stable_win64.exe --headless --path game --script res://tests/test_tutorial_overlay.gd

const TutorialOverlay = preload("res://scripts/tutorial_overlay.gd")

var _failures: Array = []
var _closed_count: int = 0
var _seen_path := ""


func _initialize() -> void:
	call_deferred("_run")


func _on_closed() -> void:
	_closed_count += 1


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error("TUTORIAL_TEST: " + message)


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


func _button(layer: Control, node_name: String) -> Button:
	var node: Node = layer.find_child(node_name, true, false)
	if node == null or not (node is Button):
		_check(false, "missing button: " + node_name)
		return null
	return node as Button


func _press(layer: Control, node_name: String) -> void:
	var button: Button = _button(layer, node_name)
	if button != null:
		button.pressed.emit()


func _press_escape() -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.physical_keycode = KEY_ESCAPE
	event.pressed = true
	Input.parse_input_event(event)


func _page_index(layer: Control) -> int:
	return int(layer.get_meta("page_index", -1))


func _run() -> void:
	await process_frame
	_seen_path = "user://tutorial_seen_ux_test_%d.cfg" % OS.get_process_id()
	_remove_file(_seen_path)
	TutorialOverlay.set_seen_path(_seen_path)

	# --- Static page data ------------------------------------------------
	var pages: Array = TutorialOverlay.PAGES
	_check(pages.size() >= 7 and pages.size() <= 9, "expected 7-9 tutorial pages, got %d" % pages.size())
	_check(TutorialOverlay.page_count() == pages.size(), "page_count should match PAGES")
	_check(TutorialOverlay.should_auto_show(), "fresh seen state should auto-show")
	_check(not TutorialOverlay.has_seen(), "fresh seen state should not be marked seen")
	var pages_json: String = JSON.stringify(pages)
	for needle in ["目标", "五个阶段", "检查结果", "报价", "欠债", "计分", "Royal", "操作"]:
		_check(pages_json.contains(needle), "tutorial content should mention: " + needle)
	var seen_ids: Array = []
	var seen_kinds: Array = []
	for page_value in pages:
		var page: Dictionary = page_value as Dictionary
		var page_id: String = str(page.get("id", ""))
		_check(not page_id.is_empty() and not seen_ids.has(page_id), "page ids should be unique/non-empty")
		seen_ids.append(page_id)
		seen_kinds.append(str(page.get("kind", "")))
		for field in ["kicker", "title", "lead", "kind"]:
			_check(not str(page.get(field, "")).is_empty(), "page %s missing %s" % [page_id, field])

	var host := Control.new()
	host.name = "TutorialTestHost"
	root.add_child(host)
	await process_frame

	# --- Open: first page ------------------------------------------------
	var layer_value: Variant = TutorialOverlay.show_overlay(host, Callable(self, "_on_closed"))
	_check(layer_value is Control, "show_overlay should return a Control")
	if not (layer_value is Control):
		_finish(host)
		return
	var layer: Control = layer_value as Control
	await process_frame
	await process_frame
	_check(is_instance_valid(layer) and layer.visible, "tutorial layer should be visible")
	_check(layer.name == "TutorialOverlay", "layer should be named TutorialOverlay")
	_check(host.has_node("TutorialOverlay"), "layer should be parented to the host")
	_check(_page_index(layer) == 0, "should start on page 0")
	var same_layer: Control = TutorialOverlay.show_overlay(host, Callable(self, "_on_closed"))
	_check(same_layer == layer, "re-opening while visible should reuse the existing layer")
	_check(host.get_node_or_null("TutorialOverlay") == layer, "duplicate guard should keep the original layer")

	var counter := layer.find_child("TutorialPageCounter", true, false) as Label
	var title := layer.find_child("TutorialPageTitle", true, false) as Label
	var scroll := layer.find_child("TutorialScroll", true, false) as ScrollContainer
	var prev_button: Button = _button(layer, "TutorialPrevButton")
	var next_button: Button = _button(layer, "TutorialNextButton")
	var skip_button: Button = _button(layer, "TutorialSkipButton")
	var close_button: Button = _button(layer, "TutorialCloseButton")
	_check(counter != null and title != null, "page counter and title labels should exist")
	_check(scroll != null, "tutorial should have a ScrollContainer for its body")
	_check(prev_button != null and next_button != null and skip_button != null and close_button != null, "all tutorial buttons should exist")
	if counter == null or title == null or prev_button == null or next_button == null:
		_finish(host)
		return
	_check(counter.text == "1 / %d" % pages.size(), "first page counter should read 1 / N, got: " + counter.text)
	_check(title.text.contains("财富"), "first page should be the goal page")
	_check(prev_button.disabled, "previous should be disabled on the first page")
	_check(next_button.text == "下一步", "next button should read 下一步 on page 1")
	var first_text: String = _collect_text(layer)
	for needle in ["金币", "货物", "国王", "王后", "总分最高者胜"]:
		_check(first_text.contains(needle), "goal page should show: " + needle)
	_check(scroll != null and scroll.get_child_count() > 0, "scrolling page body should be populated")

	# --- Walk all pages forward ------------------------------------------
	var all_text: String = first_text
	var page_count: int = pages.size()
	var page: int = 0
	while page < page_count - 1:
		_press(layer, "TutorialNextButton")
		await process_frame
		page += 1
		_check(_page_index(layer) == page, "next should advance to page %d" % page)
		_check(counter.text == "%d / %d" % [page + 1, page_count], "page counter mismatch at page %d: %s" % [page, counter.text])
		_check(not prev_button.disabled, "previous should be enabled after page 1")
		var page_text: String = _collect_text(layer)
		_check(page_text.length() > 80, "page %d content looks empty" % (page + 1))
		all_text += "\n" + page_text
		if page == 1:
			_check(title.text.contains("市场"), "page 2 should be the five-phase overview")
			for stage in ["市场", "装袋", "申报", "检查", "回合结束"]:
				_check(page_text.contains(stage), "five-phase page should list: " + stage)
		if page == 2:
			_check(page_text.contains("蜜酒") and page_text.contains("苹果"), "declare page should show bag example cards")
		if page == 3:
			_check(page_text.contains("放行") and page_text.contains("说谎"), "inspect page should show outcomes")
		if page == 4:
			_check(page_text.contains("金币贿赂") and page_text.contains("手牌"), "offer page should cover bribe types and hand-card rule")
		if page == 5:
			_check(page_text.contains("合法") and page_text.contains("免除"), "debt page should cover the payment cascade")
		if page == 6:
			_check(page_text.contains("国王") and page_text.contains("王后"), "scoring page should show king/queen bonus rules")
		if page == 7:
			_check(page_text.contains("青苹果") and page_text.contains("皇家公鸡"), "royal page should list the Royal Goods")
		if page == 8:
			_check(title.text.contains("第一次上桌"), "last page should be the controls recap")
			_check(page_text.contains("按住 V"), "controls page should mention hold-to-talk")
	_check(page == page_count - 1, "should have reached the last page")
	_check(next_button.text == "开始游戏", "last page CTA should read 开始游戏")
	for needle in ["目标", "五个阶段", "检查结果", "报价", "欠债", "计分", "Royal", "操作"]:
		_check(all_text.contains(needle), "rendered pages should cover: " + needle)

	# --- Previous ---------------------------------------------------------
	_press(layer, "TutorialPrevButton")
	await process_frame
	_check(_page_index(layer) == page_count - 2, "previous should step back one page")
	_check(next_button.text == "下一步", "next should revert to 下一步 after leaving the last page")
	while _page_index(layer) > 0:
		_press(layer, "TutorialPrevButton")
		await process_frame
	_check(_page_index(layer) == 0, "previous should reach the first page")
	_check(prev_button.disabled, "previous should be disabled again on the first page")
	_press(layer, "TutorialPrevButton")
	await process_frame
	_check(_page_index(layer) == 0, "previous on the first page should stay on page 0")

	# --- Close via 跳过 ----------------------------------------------------
	_press(layer, "TutorialSkipButton")
	await process_frame
	await process_frame
	await process_frame
	_check(not is_instance_valid(layer), "跳过 should free the layer")
	_check(host.get_node_or_null("TutorialOverlay") == null, "跳过 should remove the overlay node")
	_check(_closed_count == 1, "跳过 should call on_close exactly once (got %d)" % _closed_count)
	_check(TutorialOverlay.has_seen(), "closing the tutorial should mark it as seen in the temp seen file")
	_check(not TutorialOverlay.should_auto_show(), "should_auto_show should be false after closing")
	_check(FileAccess.file_exists(_seen_path), "temp seen file should exist")

	# --- Close via Esc (reopen still allowed after seen) ------------------
	var layer_esc_value: Variant = TutorialOverlay.show_overlay(host, Callable(self, "_on_closed"))
	_check(layer_esc_value is Control, "tutorial should still open when already seen")
	if layer_esc_value is Control:
		var layer_esc: Control = layer_esc_value as Control
		await process_frame
		await process_frame
		_press_escape()
		await process_frame
		await process_frame
		await process_frame
		_check(not is_instance_valid(layer_esc), "Esc should free the tutorial layer")
		_check(host.get_node_or_null("TutorialOverlay") == null, "Esc should remove the overlay node")
		_check(_closed_count == 2, "Esc should call on_close exactly once (got %d)" % _closed_count)

	# --- Close via 关闭 button --------------------------------------------
	var layer_close_value: Variant = TutorialOverlay.show_overlay(host, Callable(self, "_on_closed"))
	if layer_close_value is Control:
		var layer_close: Control = layer_close_value as Control
		await process_frame
		await process_frame
		_press(layer_close, "TutorialCloseButton")
		await process_frame
		await process_frame
		await process_frame
		_check(not is_instance_valid(layer_close), "关闭 button should free the tutorial layer")
		_check(_closed_count == 3, "关闭 should call on_close exactly once (got %d)" % _closed_count)
	else:
		_check(false, "tutorial did not reopen for the close-button check")

	# --- Finish via 开始游戏 on the last page ------------------------------
	var layer_finish_value: Variant = TutorialOverlay.show_overlay(host, Callable(self, "_on_closed"))
	if layer_finish_value is Control:
		var layer_finish: Control = layer_finish_value as Control
		await process_frame
		await process_frame
		var guard: int = 0
		while _page_index(layer_finish) < page_count - 1 and guard < 20:
			_press(layer_finish, "TutorialNextButton")
			await process_frame
			guard += 1
		_check(_page_index(layer_finish) == page_count - 1, "should reach the last page before finishing")
		_press(layer_finish, "TutorialNextButton")
		await process_frame
		await process_frame
		await process_frame
		_check(not is_instance_valid(layer_finish), "开始游戏 should free the tutorial layer")
		_check(_closed_count == 4, "开始游戏 should call on_close exactly once (got %d)" % _closed_count)
	else:
		_check(false, "tutorial did not reopen for the finish check")

	# --- reset_seen -------------------------------------------------------
	TutorialOverlay.reset_seen()
	_check(TutorialOverlay.should_auto_show(), "reset_seen should make the tutorial eligible for auto-show again")
	_check(not TutorialOverlay.has_seen(), "reset_seen should clear the seen flag")

	# --- Cleanup ----------------------------------------------------------
	_remove_file(_seen_path)
	TutorialOverlay.set_seen_path(TutorialOverlay.SEEN_PATH)
	_finish(host)


func _finish(host: Node) -> void:
	if is_instance_valid(host):
		host.queue_free()
	await process_frame
	await process_frame
	if _failures.is_empty():
		print("TUTORIAL_TEST_OK pages=%d closed_count=%d buttons=next/prev/skip/close/finish" % [TutorialOverlay.page_count(), _closed_count])
		quit(0)
	else:
		print("TUTORIAL_TEST_FAILED count=%d" % _failures.size())
		for failure in _failures:
			print("  - ", failure)
		quit(1)
