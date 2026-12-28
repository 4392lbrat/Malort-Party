extends Node
## Malort-Party main autoload. Registered via override.cfg as "Malort"; lives in malort.pck.
## No class_name: the game's global class cache is fixed at startup, so mod classes
## must be referenced by path (preload) instead.

const MOD_VERSION: String = "0.4.0"
const MAIN_MENU_SCENE: String = "res://scenes/main_menu/main_menu.tscn"
const SETTINGS_PATH: String = "user://malort_settings.json"

const Rules = preload("res://malort/drinking/rules.gd")
const Director = preload("res://malort/drinking/director.gd")

var drinking: Node  # Director, at /root/Malort/Drinking on every peer
var _badge_layer: CanvasLayer
var _badge: Button
var _main_menu_seen: bool = false


func _init() -> void:
	# Separate modded lobbies from vanilla ones: the host refuses clients whose version differs.
	Globals.game_version = "%s+malort.%s" % [Globals.game_version, MOD_VERSION]


func _ready() -> void:
	drinking = Director.new()
	drinking.name = "Drinking"
	add_child(drinking)
	drinking.intensity = _load_settings().get("intensity", "normal")

	_build_badge()
	get_tree().node_added.connect(_on_node_added)
	print("[Malort] v%s loaded; game_version=%s; drinking=%s" % [MOD_VERSION, Globals.game_version, drinking.intensity])

	var args := OS.get_cmdline_user_args()
	if "--malort-selftest" in args:
		_run_selftest()
	elif "--malort-e2e" in args:
		var e2e: Node = load("res://malort/debug/e2e.gd").new()
		e2e.name = "E2E"
		add_child(e2e)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.keycode == KEY_F8 and _badge_layer.visible:  # intensity: main menu only
		_cycle_intensity()
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_F7:  # rules reference: anywhere
		drinking.toggle_reference()
		get_viewport().set_input_as_handled()


# --- Settings ---------------------------------------------------------------

func _load_settings() -> Dictionary:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	return data if data is Dictionary else {}


func _save_settings() -> void:
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"intensity": drinking.intensity}))


func _cycle_intensity() -> void:
	var i := Rules.INTENSITIES.find(drinking.intensity)
	drinking.intensity = Rules.INTENSITIES[(i + 1) % Rules.INTENSITIES.size()]
	_save_settings()
	_update_badge()


# --- Main menu badge (also the intensity toggle) ----------------------------

func _build_badge() -> void:
	_badge_layer = CanvasLayer.new()
	_badge_layer.layer = 99
	_badge_layer.visible = false
	add_child(_badge_layer)
	_badge = Button.new()
	_badge.flat = true
	_badge.focus_mode = Control.FOCUS_NONE  # don't disturb the menu's controller navigation
	_badge.add_theme_font_size_override("font_size", 26)
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		_badge.add_theme_color_override(state, Color(1.0, 0.75, 0.1))
	_badge.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_badge.position += Vector2(-24, 16)
	_badge.pressed.connect(_cycle_intensity)
	_badge_layer.add_child(_badge)
	_update_badge()


func _update_badge() -> void:
	_badge.text = "MALORT PARTY v%s  |  DRINKING: %s  [F8]  |  RULES [F7]" % [MOD_VERSION, drinking.intensity.to_upper()]


func _on_node_added(node: Node) -> void:
	# The current scene root is added directly under /root.
	if node.get_parent() != get_tree().root or node.scene_file_path == "":
		return
	var on_menu: bool = node.scene_file_path == MAIN_MENU_SCENE
	_main_menu_seen = _main_menu_seen or on_menu
	_badge_layer.visible = on_menu


# --- Headless self-test ------------------------------------------------------

func _run_selftest() -> void:
	# Waits for the main menu (or a timeout), writes a report to user:// and quits.
	var deadline: int = Time.get_ticks_msec() + 30000
	while not _main_menu_seen and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	# Quitting during the main menu's intro sequence crashes the game on exit (observed in
	# headless runs), so let the menu settle first.
	await get_tree().create_timer(10.0).timeout

	var report: Dictionary = {
		"mod_version": MOD_VERSION,
		"game_version": Globals.game_version,
		"globals_script": Globals.get_script().resource_path,
		"main_menu_reached": _main_menu_seen,
		"badge_visible": _badge_layer.visible,
		"drinking_intensity": drinking.intensity,
		"game_uid_still_resolves": ResourceUID.has_id(ResourceUID.text_to_id("uid://bkv1mt38s6xl5")),
		"minigame_count": Globals.MinigameIdentifier.size(),
	}
	var f := FileAccess.open("user://malort_selftest.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	print("[Malort] selftest: ", JSON.stringify(report))
	get_tree().quit.call_deferred()
