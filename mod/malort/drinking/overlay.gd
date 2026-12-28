extends CanvasLayer
## Full-screen drinking panel. Pure view: renders a state Dictionary sent by the director.
##   title: String
##   lines: Array[{text: String, big: bool}]                  callouts
##   give:  {giver, remaining, targets: Array[String], index, seconds, hint}  (empty = no give turn)
##   tally: Array[{name, sips, delta, finishes}]              the tab

const FONT_PATH: String = "res://fonts/whitrabt.ttf"  # the game's terminal font
const AMBER := Color(1.0, 0.75, 0.1)
const DIM := Color(0.75, 0.75, 0.75)

var _font: Font
var _box: VBoxContainer


func _init() -> void:
	layer = 98
	visible = false
	_font = load(FONT_PATH) if ResourceLoader.exists(FONT_PATH) else null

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
	panel.add_theme_stylebox_override("panel", make_panel_style())
	center.add_child(panel)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 10)
	panel.add_child(_box)


static func make_panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.04, 0.02, 0.92)
	style.border_color = AMBER
	style.set_border_width_all(3)
	style.set_content_margin_all(28)
	return style


func show_state(state: Dictionary) -> void:
	for child in _box.get_children():
		child.queue_free()
	_add(state.get("title", ""), 44, AMBER)

	for line in state.get("lines", []):
		_add(line.text, 34 if line.get("big", false) else 28, Color.WHITE)

	var give: Dictionary = state.get("give", {})
	if not give.is_empty():
		_spacer()
		_add("%s: GIVE %d SIP%s" % [give.giver, give.remaining, "" if give.remaining == 1 else "S"], 34, AMBER)
		var parts := PackedStringArray()
		for i in give.targets.size():
			parts.append("[ %s ]" % give.targets[i] if i == give.index else give.targets[i])
		_add("   ".join(parts), 32, Color.WHITE)
		_add("%s   (%ds)" % [give.hint, give.seconds], 22, DIM)

	var tally: Array = state.get("tally", [])
	if not tally.is_empty():
		_spacer()
		_add("THE TAB", 34, AMBER)
		for row in tally:
			var text := "%-12s %3d sips" % [row.name, row.sips]
			if row.delta > 0:
				text += "  (+%d)" % row.delta
			if row.finishes > 0:
				text += "  %d finished" % row.finishes
			_add(text, 28, Color.WHITE)
	visible = true


func hide_state() -> void:
	visible = false


func _add(text: String, size: int, color: Color) -> void:
	var l := Label.new()
	if _font:
		l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.text = text
	_box.add_child(l)


func _spacer() -> void:
	var s := Control.new()
	s.custom_minimum_size = Vector2(0, 12)
	_box.add_child(s)
