extends CanvasLayer
## Rules reference panel. Shown beside the briefing (ready-up) screen for the upcoming minigame,
## and toggled anywhere with F7 by the Malort autoload.

const Overlay = preload("res://malort/drinking/overlay.gd")

var _title: Label
var _body: Label


func _init() -> void:
	layer = 97
	visible = false
	var font: Font = load(Overlay.FONT_PATH) if ResourceLoader.exists(Overlay.FONT_PATH) else null

	var panel := PanelContainer.new()
	var style := Overlay.make_panel_style()
	style.set_content_margin_all(18)
	panel.add_theme_stylebox_override("panel", style)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	panel.position = Vector2(24, -180)
	panel.custom_minimum_size = Vector2(460, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	_title.add_theme_color_override("font_color", Overlay.AMBER)
	_body.add_theme_font_size_override("font_size", 20)


func show_rules(title: String, lines: PackedStringArray) -> void:
	_title.text = title
	_body.text = "\n".join(Array(lines).map(func(t): return "- " + t))
	visible = true


func hide_rules() -> void:
	visible = false
