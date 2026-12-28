extends CanvasLayer
## Rules reference panel. Shown beside the briefing (ready-up) screen for the upcoming minigame,
## and toggled anywhere with F7 by the Malort autoload.
##
## The game draws at 960x540 (stretch mode "viewport"), so these positions hold at every window size.
## On the briefing the panel is compact and sits in the empty lower part of the CONTROLS box, growing
## upward, so the controls above it stay readable.

const Overlay = preload("res://malort/drinking/overlay.gd")
## The briefing's CONTROLS box: inner left edge, width, and bottom (just above its "Page 1/2" bar).
const BRIEFING_LEFT := 140.0
const BRIEFING_WIDTH := 366.0
const BRIEFING_BOTTOM := 462.0
const SCREEN_HEIGHT := 540.0

var _panel: PanelContainer
var _style: StyleBoxFlat
var _title: Label
var _body: Label
var _box: VBoxContainer
var _compact := false


func _init() -> void:
	layer = 97
	visible = false
	var font: Font = load(Overlay.FONT_PATH) if ResourceLoader.exists(Overlay.FONT_PATH) else null

	_panel = PanelContainer.new()
	_style = Overlay.make_panel_style()
	_panel.add_theme_stylebox_override("panel", _style)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)

	_box = VBoxContainer.new()
	_panel.add_child(_box)
	_title = Label.new()
	_body = Label.new()
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for l in [_title, _body]:
		if font:
			l.add_theme_font_override("font", font)
		_box.add_child(l)
	_title.add_theme_color_override("font_color", Overlay.AMBER)


## compact: the briefing layout (small, inside the CONTROLS box); otherwise the big F7 reference.
func show_rules(title: String, lines: PackedStringArray, compact: bool = false) -> void:
	_title.text = title
	_body.text = "\n".join(Array(lines).map(func(t): return "- " + t))
	_title.add_theme_font_size_override("font_size", 16 if compact else 26)
	_body.add_theme_font_size_override("font_size", 13 if compact else 20)
	var margin := 6.0 if compact else 18.0
	_box.add_theme_constant_override("separation", 2 if compact else 8)
	_style.set_content_margin_all(margin)
	_body.custom_minimum_size = Vector2((BRIEFING_WIDTH - 2.0 * margin) if compact else 420.0, 0)
	if compact:
		_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN  # taller text grows upward
		_panel.offset_left = BRIEFING_LEFT
		_panel.offset_right = BRIEFING_LEFT + BRIEFING_WIDTH
		_panel.offset_bottom = BRIEFING_BOTTOM - SCREEN_HEIGHT
		_panel.offset_top = _panel.offset_bottom  # zero height: the text grows it upward
	else:
		_panel.set_anchors_preset(Control.PRESET_CENTER_LEFT)
		_panel.grow_vertical = Control.GROW_DIRECTION_END
		_panel.offset_left = 24.0
		_panel.offset_right = 24.0 + 460.0
		_panel.offset_top = -180.0
		_panel.offset_bottom = -180.0
	_compact = compact
	_fit.call_deferred()  # wrapped text only knows its real height once laid out
	visible = true


func hide_rules() -> void:
	visible = false


## Collapse to zero height at the anchored edge so the panel regrows to just fit its text.
func _fit() -> void:
	if _compact:
		_panel.offset_top = _panel.offset_bottom
	else:
		_panel.offset_bottom = _panel.offset_top
