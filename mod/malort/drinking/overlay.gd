extends CanvasLayer
## Full-screen "drink callouts" panel. Pure view: the director feeds it display lines.

const FONT_PATH: String = "res://fonts/whitrabt.ttf"  # the game's terminal font
const AMBER := Color(1.0, 0.75, 0.1)

var _title: Label
var _lines: VBoxContainer


func _init() -> void:
	layer = 98
	visible = false
	var font: Font = load(FONT_PATH) if ResourceLoader.exists(FONT_PATH) else null

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.04, 0.02, 0.92)
	style.border_color = AMBER
	style.set_border_width_all(3)
	style.set_content_margin_all(32)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	_title = _label(font, 44, AMBER)
	box.add_child(_title)
	_lines = VBoxContainer.new()
	_lines.add_theme_constant_override("separation", 8)
	box.add_child(_lines)


## lines: Array of {"text": String, "big": bool}
func show_callouts(title: String, lines: Array) -> void:
	_title.text = title
	for child in _lines.get_children():
		child.queue_free()
	var font: Font = _title.get_theme_font("font")
	for line in lines:
		var l := _label(font, 34 if line.get("big", false) else 28, Color.WHITE)
		l.text = line.text
		_lines.add_child(l)
	visible = true


func hide_callouts() -> void:
	visible = false


func _label(font: Font, size: int, color: Color) -> Label:
	var l := Label.new()
	if font:
		l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l
