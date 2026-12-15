extends SceneTree


func _initialize() -> void:
	var kit = load("res://scripts/ui_kit.gd")
	if kit == null:
		print("UI_KIT_LOAD_FAILED")
		quit(1)
		return
	var theme: Theme = kit.make_theme()
	print("theme=", theme != null, " default_font=", theme.default_font)
	print("summary=", kit.legal_counts_text([1, 2, 0, 3]))
	print("cards=", kit.card_counts_text([0, 0, 0, 0, 1, 2, 0, 0]))
	var button: Button = kit.make_button("测试", "primary")
	print("button=", button.text, " min=", button.custom_minimum_size)
	var label: Label = kit.make_title("诺丁汉警长", 40)
	print("label=", label.text)
	quit(0)
