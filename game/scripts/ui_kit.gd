extends RefCounted
## Shared visual language and small Control-building helpers for all screens.

const CARD_IDS := [
	"apple", "cheese", "bread", "chicken", "pepper", "mead", "silk", "crossbow",
	"green_apple", "golden_apple", "gouda_cheese", "bleu_cheese",
	"rye_bread", "pumpernickel_bread", "royal_rooster",
]
const CARD_NAMES_CN := [
	"苹果", "奶酪", "面包", "鸡肉", "胡椒", "蜜酒", "丝绸", "强弩",
	"青苹果", "金苹果", "古达奶酪", "蓝纹奶酪", "黑麦面包", "裸麦面包", "皇家公鸡",
]
const CARD_NAMES_EN := [
	"Apple", "Cheese", "Bread", "Chicken", "Pepper", "Mead", "Silk", "Crossbow",
	"Green Apples", "Golden Apples", "Gouda Cheese", "Bleu Cheese",
	"Rye Bread", "Pumpernickel Bread", "Royal Rooster",
]
const CARD_VALUES := [2, 3, 3, 4, 6, 7, 8, 9, 4, 6, 6, 9, 6, 9, 8]
const CARD_PENALTIES := [2, 2, 2, 2, 4, 4, 4, 4, 3, 4, 4, 5, 4, 5, 4]
const CARD_LEGAL := [true, true, true, true, false, false, false, false, false, false, false, false, false, false, false]
const CARD_ROYAL := [false, false, false, false, false, false, false, false, true, true, true, true, true, true, true]
const CARD_ROYAL_TYPE := [-1, -1, -1, -1, -1, -1, -1, -1, 0, 0, 1, 1, 2, 2, 3]
const CARD_ROYAL_COUNT := [0, 0, 0, 0, 0, 0, 0, 0, 2, 3, 2, 3, 2, 3, 2]

const BG_COLOR := Color("#120d08")
const WOOD := Color("#20160e")
const WOOD_LIGHT := Color("#352518")
const PANEL_BG := Color(0.11, 0.08, 0.052, 0.94)
const PANEL_BG_SOLID := Color("#21170f")
const PANEL_BG_SOFT := Color(0.18, 0.13, 0.085, 0.92)
const PARCHMENT := Color("#ead8b1")
const PARCHMENT_DARK := Color("#cbb17d")
const INK := Color("#24170d")
const GOLD := Color("#d7aa55")
const GOLD_BRIGHT := Color("#f4d27f")
const GOLD_DIM := Color("#9d7e48")
const TEXT := Color("#f2e6ce")
const MUTED := Color("#b7a383")
const GREEN := Color("#6aa35f")
const GREEN_DARK := Color("#2f5b2b")
const RED := Color("#ce6154")
const RED_DARK := Color("#6c2a22")
const BLUE := Color("#82a8cf")

const CARD_ART_DIR := "res://assets/art/cards/"
const TABLE_BG_PATH := "res://assets/art/table_bg.png"
const APP_ICON_PATH := "res://assets/art/app_icon.png"

static var _cached_theme: Theme
static var _body_font: SystemFont
static var _title_font: SystemFont
static var _card_textures: Dictionary = {}
static var _runtime_textures: Dictionary = {}


static func body_font() -> SystemFont:
	if _body_font == null:
		_body_font = SystemFont.new()
		_body_font.font_names = PackedStringArray([
			"Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC",
			"Noto Sans CJK SC", "Source Han Sans SC", "WenQuanYi Micro Hei", "Arial",
		])
		_body_font.font_weight = 400
		_body_font.allow_system_fallback = true
	return _body_font


static func title_font() -> SystemFont:
	if _title_font == null:
		_title_font = SystemFont.new()
		_title_font.font_names = PackedStringArray([
			"KaiTi", "STKaiti", "Kaiti SC", "SimSun", "Songti SC",
			"Microsoft YaHei", "Noto Serif CJK SC", "Georgia", "serif",
		])
		_title_font.font_weight = 700
		_title_font.allow_system_fallback = true
	return _title_font


static func flat_style(bg: Color, border: Color = Color.TRANSPARENT, border_width: int = 1, radius: int = 8, margin_h: int = 14, margin_v: int = 8) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = margin_h
	style.content_margin_right = margin_h
	style.content_margin_top = margin_v
	style.content_margin_bottom = margin_v
	return style


static func make_theme() -> Theme:
	if _cached_theme != null:
		return _cached_theme
	var theme := Theme.new()
	var font := body_font()
	theme.default_font = font
	theme.default_font_size = 18

	theme.set_font("font", "Label", font)
	theme.set_font_size("font_size", "Label", 18)
	theme.set_color("font_color", "Label", TEXT)

	theme.set_font("font", "Button", font)
	theme.set_font_size("font_size", "Button", 18)
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", GOLD_BRIGHT)
	theme.set_color("font_pressed_color", "Button", GOLD_BRIGHT)
	theme.set_color("font_focus_color", "Button", GOLD_BRIGHT)
	theme.set_color("font_disabled_color", "Button", Color(MUTED, 0.55))
	theme.set_stylebox("normal", "Button", flat_style(Color("#352519"), Color("#695236"), 1, 8, 16, 9))
	theme.set_stylebox("hover", "Button", flat_style(Color("#473424"), GOLD, 1, 8, 16, 9))
	theme.set_stylebox("pressed", "Button", flat_style(Color("#21160e"), GOLD_DIM, 1, 8, 16, 9))
	theme.set_stylebox("disabled", "Button", flat_style(Color("#2a2119"), Color("#3d2f22"), 1, 8, 16, 9))
	theme.set_stylebox("focus", "Button", flat_style(Color(0, 0, 0, 0), GOLD_DIM, 1, 8, 16, 9))

	theme.set_font("font", "OptionButton", font)
	theme.set_font_size("font_size", "OptionButton", 18)
	theme.set_color("font_color", "OptionButton", TEXT)
	theme.set_color("font_hover_color", "OptionButton", GOLD_BRIGHT)
	theme.set_color("font_pressed_color", "OptionButton", GOLD_BRIGHT)
	theme.set_stylebox("normal", "OptionButton", flat_style(Color("#352519"), Color("#695236"), 1, 8, 14, 8))
	theme.set_stylebox("hover", "OptionButton", flat_style(Color("#473424"), GOLD, 1, 8, 14, 8))
	theme.set_stylebox("pressed", "OptionButton", flat_style(Color("#21160e"), GOLD_DIM, 1, 8, 14, 8))
	theme.set_stylebox("focus", "OptionButton", flat_style(Color(0, 0, 0, 0), GOLD_DIM, 1, 8, 14, 8))

	theme.set_font("font", "LineEdit", font)
	theme.set_font_size("font_size", "LineEdit", 18)
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", Color(MUTED, 0.7))
	theme.set_color("caret_color", "LineEdit", GOLD_BRIGHT)
	theme.set_color("selection_color", "LineEdit", Color(GOLD, 0.35))
	theme.set_stylebox("normal", "LineEdit", flat_style(Color("#1d140d"), Color("#56422d"), 1, 6, 12, 8))
	theme.set_stylebox("focus", "LineEdit", flat_style(Color("#21170f"), GOLD_DIM, 1, 6, 12, 8))
	theme.set_stylebox("read_only", "LineEdit", flat_style(Color("#17110c"), Color("#3a2c1e"), 1, 6, 12, 8))

	theme.set_font("font", "CheckBox", font)
	theme.set_font_size("font_size", "CheckBox", 17)
	theme.set_color("font_color", "CheckBox", TEXT)
	theme.set_color("font_hover_color", "CheckBox", GOLD_BRIGHT)
	theme.set_color("font_pressed_color", "CheckBox", GOLD)

	theme.set_stylebox("panel", "PanelContainer", flat_style(PANEL_BG, Color("#5b452e"), 1, 10, 14, 12))
	theme.set_stylebox("panel", "Panel", flat_style(PANEL_BG, Color("#5b452e"), 1, 10, 14, 12))

	theme.set_font("normal_font", "RichTextLabel", font)
	theme.set_font_size("normal_font_size", "RichTextLabel", 17)
	theme.set_color("default_color", "RichTextLabel", TEXT)

	_cached_theme = theme
	return theme


static func make_label(text: String = "", size: int = 18, color: Color = TEXT, wrap: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", body_font())
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


static func make_title(text: String, size: int = 52, color: Color = GOLD_BRIGHT) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", title_font())
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	return label


static func make_button(text: String, variant: String = "normal") -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, 42)
	if variant == "primary":
		button.add_theme_stylebox_override("normal", flat_style(Color("#c69a48"), Color("#f0cf86"), 1, 8, 18, 9))
		button.add_theme_stylebox_override("hover", flat_style(Color("#e0b45e"), Color("#fff0bf"), 1, 8, 18, 9))
		button.add_theme_stylebox_override("pressed", flat_style(Color("#9d7939"), Color("#e3c27a"), 1, 8, 18, 9))
		button.add_theme_stylebox_override("focus", flat_style(Color(0, 0, 0, 0), Color("#f0cf86"), 1, 8, 18, 9))
		button.add_theme_color_override("font_color", INK)
		button.add_theme_color_override("font_hover_color", INK)
		button.add_theme_color_override("font_pressed_color", INK)
		button.add_theme_color_override("font_focus_color", INK)
	elif variant == "danger":
		button.add_theme_stylebox_override("normal", flat_style(Color("#8e3b32"), Color("#d28477"), 1, 8, 18, 9))
		button.add_theme_stylebox_override("hover", flat_style(Color("#b04a3f"), Color("#f0a89b"), 1, 8, 18, 9))
		button.add_theme_stylebox_override("pressed", flat_style(Color("#682b24"), Color("#c97a6e"), 1, 8, 18, 9))
		button.add_theme_color_override("font_hover_color", Color("#fff4ed"))
	elif variant == "ghost":
		button.add_theme_stylebox_override("normal", flat_style(Color(0, 0, 0, 0), Color(MUTED, 0.35), 1, 8, 14, 8))
		button.add_theme_stylebox_override("hover", flat_style(Color(GOLD, 0.12), GOLD, 1, 8, 14, 8))
		button.add_theme_stylebox_override("pressed", flat_style(Color(0, 0, 0, 0.2), GOLD_DIM, 1, 8, 14, 8))
		button.add_theme_color_override("font_color", MUTED)
		button.add_theme_color_override("font_hover_color", GOLD_BRIGHT)
	return button


static func make_panel(style: StyleBoxFlat = null) -> PanelContainer:
	var panel := PanelContainer.new()
	if style != null:
		panel.add_theme_stylebox_override("panel", style)
	return panel


static func make_dark_panel(margin_h: int = 14, margin_v: int = 12) -> PanelContainer:
	return make_panel(flat_style(Color(0.08, 0.059, 0.039, 0.9), Color("#4d3b28"), 1, 10, margin_h, margin_v))


static func make_spacer(height: int = 10) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, height)
	return spacer


static func make_hsep() -> HSeparator:
	var separator := HSeparator.new()
	separator.modulate = Color(GOLD, 0.35)
	return separator


static func add_background(root: Control, dim_alpha: float = 0.42) -> void:
	var base := ColorRect.new()
	base.color = BG_COLOR
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(base)
	var background_texture := runtime_texture(TABLE_BG_PATH)
	if background_texture != null:
		var background := TextureRect.new()
		background.texture = background_texture
		background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		background.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		background.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		background.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(background)
	if dim_alpha > 0.0:
		var dim := ColorRect.new()
		dim.color = Color(0.035, 0.024, 0.014, dim_alpha)
		dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(dim)


static func card_texture(card_type: int, back: bool = false) -> Texture2D:
	if card_type < 0 or card_type >= CARD_IDS.size():
		return null
	var key := "back" if back else str(card_type)
	if _card_textures.has(key):
		return _card_textures[key]
	var path: String = CARD_ART_DIR + ("card_back.png" if back else str(CARD_IDS[card_type]) + ".png")
	var texture := runtime_texture(path)
	_card_textures[key] = texture
	return texture


static func runtime_texture(path: String) -> Texture2D:
	if _runtime_textures.has(path):
		return _runtime_textures[path]
	var texture: Texture2D = null
	if ResourceLoader.exists(path):
		texture = load(path) as Texture2D
	if texture == null:
		var absolute := ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(absolute):
			var image := Image.load_from_file(absolute)
			if image != null:
				image.generate_mipmaps()
				texture = ImageTexture.create_from_image(image)
	_runtime_textures[path] = texture
	return texture


static func make_card_image(card_type: int, size: Vector2, back: bool = false) -> Control:
	var container := Control.new()
	container.custom_minimum_size = size
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var texture := card_texture(card_type, back)
	if texture != null:
		var image := TextureRect.new()
		image.texture = texture
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		image.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		container.add_child(image)
	else:
		var fallback := PanelContainer.new()
		fallback.add_theme_stylebox_override("panel", flat_style(
			Color("#3a2b1c") if not back else Color("#4c2a22"),
			Color(GREEN if not back else RED, 0.85), 2, 8, 6, 6))
		fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var label := make_label(CARD_NAMES_CN[card_type] if not back else "诺丁汉", 16, TEXT)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		fallback.add_child(label)
		container.add_child(fallback)
	return container


static func make_hand_card_button(card_type: int, size: Vector2, selected: bool, selectable: bool) -> Button:
	var button := Button.new()
	button.custom_minimum_size = size
	button.focus_mode = Control.FOCUS_NONE
	button.flat = true
	button.clip_contents = false
	button.disabled = not selectable
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if selectable else Control.CURSOR_ARROW
	button.add_theme_stylebox_override("normal", flat_style(Color(0, 0, 0, 0), Color.TRANSPARENT, 0, 6, 0, 0))
	button.add_theme_stylebox_override("hover", flat_style(Color(GOLD, 0.12), GOLD, 2, 8, 0, 0))
	button.add_theme_stylebox_override("pressed", flat_style(Color(0, 0, 0, 0.15), GOLD, 2, 8, 0, 0))
	button.add_theme_stylebox_override("disabled", flat_style(Color(0, 0, 0, 0), Color.TRANSPARENT, 0, 6, 0, 0))
	var image := make_card_image(card_type, size)
	image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	button.add_child(image)
	if selected:
		var overlay := Panel.new()
		overlay.add_theme_stylebox_override("panel", flat_style(Color(GOLD_BRIGHT, 0.14), GOLD_BRIGHT, 3, 10, 0, 0))
		overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(overlay)
		var tag := make_label("已选", 14, INK)
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var tag_panel := PanelContainer.new()
		tag_panel.add_theme_stylebox_override("panel", flat_style(GOLD_BRIGHT, GOLD_BRIGHT, 1, 4, 6, 1))
		tag_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		tag_panel.offset_left = -22
		tag_panel.offset_right = 22
		tag_panel.offset_top = -10
		tag_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tag_panel.add_child(tag)
		button.add_child(tag_panel)
	return button


static func card_counts_text(counts: Array, include_zero: bool = false) -> String:
	var parts: Array = []
	for index in range(mini(counts.size(), CARD_NAMES_CN.size())):
		var amount := int(counts[index])
		if amount > 0 or include_zero:
			parts.append("%s×%d" % [CARD_NAMES_CN[index], amount])
	if parts.is_empty():
		return "无"
	return "、".join(parts)


static func empty_counts() -> Array:
	var result: Array = []
	result.resize(CARD_IDS.size())
	result.fill(0)
	return result


static func legal_counts_text(legal: Array) -> String:
	var parts: Array = []
	for index in range(mini(legal.size(), 4)):
		parts.append("%s%d" % [CARD_NAMES_CN[index], int(legal[index])])
	return " · ".join(parts)


static func clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


static func color_hex(color: Color) -> String:
	return "#" + color.to_html(false)
