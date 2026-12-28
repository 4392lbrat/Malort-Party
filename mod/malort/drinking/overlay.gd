extends Node
## The drinking break screen. Pure view: renders a state Dictionary sent by the director.
##   title: String
##   lines: Array[{name, action, reasons, big, text}]          callouts (text: all of it, for logs)
##   give:  {giver, remaining, targets: Array[String], index, seconds, hint}  (empty = no give turn)
##   tally: Array[{name, sips, delta, finishes}]              the tab
##
## It's drawn inside the game's intermission viewport (mount()), the one the briefing and score
## screens use, so it lands on the CRT monitor with the game's green tint, curve and grain like the
## rest of the intermission. Without that viewport (a game update moved it) it falls back to a
## layer over the whole window. Laid out at the viewport's 1920x1080 and scaled to fit elsewhere.

const FONT_PATH: String = "res://fonts/whitrabt.ttf"  # the game's terminal font
const GREEN := Color(0.74, 1.0, 0.66)  # the intermission screens' phosphor green
const DIM := Color(0.38, 0.62, 0.34)
const BACKGROUND := Color(0.01, 0.03, 0.01, 0.97)
const DESIGN := Vector2(1920, 1080)
const MARGIN := Vector2(150, 100)  # clear of the CRT's curved corners

var _font: Font
var _layer: CanvasLayer  # the fallback
var _screen: Control
var _content: VBoxContainer
var _state: Dictionary = {}  # what's showing ({} = hidden)


func _init() -> void:
	_font = load(FONT_PATH) if ResourceLoader.exists(FONT_PATH) else null
	_layer = CanvasLayer.new()
	_layer.layer = 98
	add_child(_layer)


## Draw on this viewport (the game's intermission CRT), or on our own layer when null.
func mount(viewport: Viewport) -> void:
	if is_instance_valid(_screen):
		_screen.queue_free()
	_screen = _build()
	(viewport if viewport else _layer).add_child(_screen)
	var host: Vector2 = Vector2(viewport.size) if viewport else _layer.get_viewport().get_visible_rect().size
	_screen.scale = Vector2.ONE * (host.y / DESIGN.y)
	if not _state.is_empty():
		show_state(_state)


func is_showing() -> bool:
	return not _state.is_empty()


func show_state(state: Dictionary) -> void:
	_state = state
	if not is_instance_valid(_screen):  # its viewport went with the session
		mount(null)
	for child in _content.get_children():
		child.queue_free()
	_add(_content, "INTERMISSION // HYDRATION PROTOCOL", 38, DIM)
	_add(_content, state.get("title", ""), 110, GREEN)
	_rule()

	var lines: Array = state.get("lines", [])
	if lines.is_empty():
		_add(_content, "NOBODY DRINKS", 64, GREEN)
	var grid := _grid(3)
	for line in lines:
		_name(grid, line.get("name", ""), 64)
		_add(grid, line.get("action", line.get("text", "")), 64, GREEN)
		var why := _add(grid, line.get("reasons", ""), 42, DIM)
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		why.custom_minimum_size = Vector2(300, 0)
		why.size_flags_horizontal = Control.SIZE_EXPAND_FILL  # whatever width the other columns leave

	var give: Dictionary = state.get("give", {})
	if not give.is_empty():
		_gap()
		_add(_content, "%s GIVES %d SIP%s" % [_short(give.giver), give.remaining, "" if give.remaining == 1 else "S"], 72, GREEN)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 28)
		_content.add_child(row)
		for i in give.targets.size():
			_chip(row, give.targets[i], i == give.index)
		_add(_content, "%s   %d" % [give.hint, give.seconds], 42, DIM)

	var tally: Array = state.get("tally", [])
	if not tally.is_empty():
		_gap()
		_add(_content, "THE TAB", 80, GREEN)
		var tab := _grid(4)
		for r in tally:
			_name(tab, r.name, 64)
			_add(tab, "%d SIP%s" % [r.sips, "" if r.sips == 1 else "S"], 64, GREEN)
			_add(tab, "+%d" % r.delta if r.delta > 0 else "", 64, GREEN)
			_add(tab, "%d FINISHED" % r.finishes if r.finishes > 0 else "", 44, DIM)
	_screen.visible = true


func hide_state() -> void:
	_state = {}
	if is_instance_valid(_screen):
		_screen.visible = false


func _build() -> Control:
	var root := Control.new()
	root.name = "MalortDrinks"
	root.size = DESIGN
	root.z_index = 50  # over the intermission's own controls
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.visible = false
	var back := ColorRect.new()
	back.color = BACKGROUND
	back.size = DESIGN
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(back)
	var frame := Panel.new()
	var style := StyleBoxFlat.new()
	style.draw_center = false
	style.border_color = DIM
	style.set_border_width_all(4)
	frame.add_theme_stylebox_override("panel", style)
	frame.position = MARGIN
	frame.size = DESIGN - 2.0 * MARGIN
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(frame)
	_content = VBoxContainer.new()
	_content.position = MARGIN + Vector2(56, 36)
	_content.size = Vector2(DESIGN.x - 2.0 * MARGIN.x - 112, 0)
	_content.add_theme_constant_override("separation", 14)
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_content)
	return root


func _add(parent: Node, text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	if _font:
		l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.text = text
	parent.add_child(l)
	return l


func _grid(columns: int) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 56)
	grid.add_theme_constant_override("v_separation", 8)
	_content.add_child(grid)
	return grid


## A target in the give picker: a box, filled in when it's the one picked.
func _chip(parent: Node, text: String, picked: bool) -> void:
	var chip := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = GREEN
	style.draw_center = picked
	style.border_color = GREEN
	style.set_border_width_all(4)
	style.content_margin_left = 28
	style.content_margin_right = 28
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	chip.add_theme_stylebox_override("panel", style)
	parent.add_child(chip)
	_add(chip, _short(text), 68, BACKGROUND if picked else GREEN)


func _rule() -> void:
	var line := ColorRect.new()
	line.color = DIM
	line.custom_minimum_size = Vector2(0, 4)
	_content.add_child(line)
	_gap(8)


func _gap(height: float = 36) -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, height)
	_content.add_child(gap)


## A player name in a table column: long (Steam) names are cut short rather than pushing the
## columns off the screen.
func _name(parent: Node, text: String, size: int) -> void:
	var l := _add(parent, text, size, GREEN)
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.custom_minimum_size = Vector2(size * 7, 0)  # about 11 characters of the terminal font
	l.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


static func _short(text: String, most: int = 14) -> String:
	return text if text.length() <= most else text.left(most - 3) + "..."
