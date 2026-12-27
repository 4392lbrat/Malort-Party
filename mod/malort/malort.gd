extends Node
## Malort-Party main autoload. Registered via override.cfg as "Malort"; lives in malort.pck.
## No class_name: the game's global class cache is fixed at startup, so mod classes
## must be referenced by path (preload) instead.

const MOD_VERSION: String = "0.1.0"
const MAIN_MENU_SCENE: String = "res://scenes/main_menu/main_menu.tscn"

var _badge_layer: CanvasLayer
var _main_menu_seen: bool = false


func _init() -> void:
	# Separate modded lobbies from vanilla ones: the host refuses clients whose version differs.
	Globals.game_version = "%s+malort.%s" % [Globals.game_version, MOD_VERSION]


func _ready() -> void:
	print("[Malort] v%s loaded; game_version=%s" % [MOD_VERSION, Globals.game_version])
	_build_badge()
	get_tree().node_added.connect(_on_node_added)
	if "--malort-selftest" in OS.get_cmdline_user_args():
		_run_selftest()


func _build_badge() -> void:
	_badge_layer = CanvasLayer.new()
	_badge_layer.layer = 99
	_badge_layer.visible = false
	add_child(_badge_layer)
	var label := Label.new()
	label.text = "MALORT PARTY v%s" % MOD_VERSION
	label.add_theme_font_size_override("font_size", 28)
	label.add_theme_color_override("font_color", Color(1.0, 0.75, 0.1))
	label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	label.position += Vector2(-24, 16)
	label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_badge_layer.add_child(label)


func _on_node_added(node: Node) -> void:
	# The current scene root is added directly under /root.
	if node.get_parent() != get_tree().root:
		return
	var on_menu: bool = node.scene_file_path == MAIN_MENU_SCENE
	if on_menu:
		_main_menu_seen = true
	if node.scene_file_path != "":
		_badge_layer.visible = on_menu


func _run_selftest() -> void:
	# Waits for the main menu (or a timeout), writes a report to user:// and quits.
	var deadline: int = Time.get_ticks_msec() + 30000
	while not _main_menu_seen and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	# Quitting during the main menu's intro sequence crashes the game on exit (observed in
	# headless runs), so let the menu settle first.
	await get_tree().create_timer(10.0).timeout

	var autoload_order: Array[String] = []
	for child in get_tree().root.get_children():
		autoload_order.append(String(child.name))

	var report: Dictionary = {
		"mod_version": MOD_VERSION,
		"game_version": Globals.game_version,
		"globals_script": Globals.get_script().resource_path,
		"main_menu_reached": _main_menu_seen,
		"badge_visible": _badge_layer.visible,
		"root_children_order": autoload_order,
		"game_uid_still_resolves": ResourceUID.has_id(ResourceUID.text_to_id("uid://bkv1mt38s6xl5")),
		"game_scene_loads": load(MAIN_MENU_SCENE) != null,
		"minigame_count": Globals.MinigameIdentifier.size(),
	}
	var f := FileAccess.open("user://malort_selftest.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	print("[Malort] selftest: ", JSON.stringify(report))
	get_tree().quit.call_deferred()
