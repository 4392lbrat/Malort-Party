extends CanvasLayer
## The F7 drinking-rules reference, toggled anywhere (including the main menu) by the Malort autoload.
## The rules for the minigame coming up are a page of the briefing screen instead
## (patches/briefing_screen.gd).

const Overlay = preload("res://malort/drinking/overlay.gd")

var _title: Label
var _body: Label


func _init() -> void:
	layer = 97
	visible = false
	var font: Font = load(Overlay.FONT_PATH) if ResourceLoader.exists(Overlay.FONT_PATH) else null
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.05, 0.02, 0.94)
	style.border_color = Overlay.GREEN
	style.set_border_width_all(2)
	style.set_content_margin_all(18)
	panel.add_theme_stylebox_override("panel", style)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	panel.offset_left = 24.0
	panel.offset_right = 24.0 + 460.0
	panel.offset_top = -180.0
	panel.offset_bottom = -180.0
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	_title = Label.new()
	_body = Label.new()
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size = Vector2(420, 0)
	for l in [_title, _body]:
		if font:
			l.add_theme_font_override("font", font)
		box.add_child(l)
	_title.add_theme_font_size_override("font_size", 26)
	_title.add_theme_color_override("font_color", Overlay.GREEN)
	_body.add_theme_font_size_override("font_size", 20)
	_body.add_theme_color_override("font_color", Overlay.GREEN.darkened(0.15))


func show_rules(title: String, lines: PackedStringArray) -> void:
	_title.text = title
	_body.text = "\n".join(Array(lines).map(func(t): return "- " + t))
	visible = true


func hide_rules() -> void:
	visible = false
