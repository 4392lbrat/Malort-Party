extends Node
## Set dressing in the game's own look (dystopian industrial): its grimy photo textures tiled in world
## space (grime_surface.gdshader) and some of its props, both used by res:// path at runtime, so
## nothing of the game's is copied into the mod. If an update drops one, that piece is skipped with
## a warning. Every minigame has one (malort_minigame.dressing), plus the bar pieces built from them:
## counters, a backlit back bar full of bottles, neon signs, pendant lamps, stools and kegs.
##
## Everything here is static scenery: build it once, every peer the same (seeded where random).

const SurfaceShader = preload("res://malort/minigames/shared/grime_surface.gdshader")

const MG := "res://minigames/manufacture_gun/models/manufacture gun artwork pass2/manufacture gun artwork pass2_"
## name -> [texture, metres per repeat, part of the texture to tile (x, y, w, h), tint, roughness, metallic]
const SURFACES := {
	"brick": [MG + "brick wall1.png", 1.8, Vector4(0, 0, 1, 1), Color(0.85, 0.8, 0.78), 0.9, 0.0],
	"plaster": ["res://minigames/chisel_gauntlet_multiplayer/models/chisel gauntlet art2/chisel gauntlet art2_plaster damaged.png",
		2.4, Vector4(0, 0, 1, 1), Color(0.72, 0.68, 0.62), 0.9, 0.0],
	"concrete": [MG + "cement2.png", 1.6, Vector4(0, 0, 1, 1), Color(0.8, 0.78, 0.75), 0.9, 0.0],
	"tiles": ["res://minigames/burn_recycle/models/burn recycle visuals6/burn recycle visuals6_bnr floor tiles.png",
		2.0, Vector4(0, 0, 1, 1), Color(0.7, 0.66, 0.62), 0.8, 0.0],
	"planks": [MG + "wood planks2.png", 1.0, Vector4(0, 0, 0.58, 1), Color(0.85, 0.68, 0.5), 0.8, 0.0],
	"dark_planks": [MG + "wood planks2.png", 1.0, Vector4(0, 0, 0.58, 1), Color(0.5, 0.36, 0.26), 0.6, 0.0],
	"rust": [MG + "metal rust1.png", 1.4, Vector4(0, 0, 1, 1), Color(0.85, 0.8, 0.75), 0.7, 0.3],
	"corrugated": [MG + "metal seawall.png", 1.0, Vector4(0, 0, 1, 1), Color(0.8, 0.72, 0.65), 0.7, 0.3],
	"steel": [MG + "metal worn grey1.png", 1.2, Vector4(0, 0, 1, 1), Color(0.75, 0.75, 0.75), 0.45, 0.6],
	"dark_steel": [MG + "metal worn grey1.png", 1.2, Vector4(0, 0, 1, 1), Color(0.3, 0.3, 0.32), 0.5, 0.6],
	"grate": ["res://minigames/forklift_certified/models/forklift certified visuals1/forklift certified visuals1_grate.png",
		0.6, Vector4(0, 0, 1, 1), Color(0.7, 0.7, 0.7), 0.6, 0.5],
	"panel": ["res://minigames/green_pea/models/pea dinner scene4/pea dinner scene4_metal wall panel3.png",
		1.6, Vector4(0, 0, 1, 1), Color(0.75, 0.72, 0.68), 0.7, 0.3],
}

const SMOKE := "res://minigames/smoke_break/models/smoke break near final3/smoke break near final3.glb"
const FACTORY := "res://minigames/manufacture_gun/models/manufacture gun artwork pass2/manufacture gun artwork pass2.glb"
const OFFICE := "res://minigames/knife_at_the_office/models/kato office art1/kato office art1.glb"
const DINER := "res://minigames/green_pea/models/pea dinner scene4/pea dinner scene4.glb"
## The game's props we borrow: name -> [model, node in it]
const GAME_PROPS := {
	"radiator": [SMOKE, "radiator_002"],
	"crate": [SMOKE, "crate1_003"],
	"no_smoking": [SMOKE, "no smoking sign"],
	"fire_alarm": [SMOKE, "fire switch"],
	"pallet": [FACTORY, "pallet"],
	"door": [FACTORY, "door rusted1"],
	"trolley": [FACTORY, "desk trolley"],
	"box": [DINER, "cardboard box"],
	"shelf": [DINER, "shelf"],
	"chair": [DINER, "chair player0"],
	"cabinet": [OFFICE, "cabinet large"],
	"boiler": [OFFICE, "boiler"],
}

const WARM := Color(1.0, 0.72, 0.42)

var props: Node  # the minigame's (for bottles)
var _cache: Dictionary = {}
var _models: Dictionary = {}  # model path -> an instance (outside the tree) to copy props from


func _exit_tree() -> void:
	for model in _models.values():
		if is_instance_valid(model):
			model.free()
	_models.clear()


# --- Surfaces and basic shapes ---------------------------------------------------------------------

## A SURFACES material, tinted further by `tint`.
func surface(surface_name: String, tint: Color = Color.WHITE) -> Material:
	var key := "%s %s" % [surface_name, tint.to_html()]
	if _cache.has(key):
		return _cache[key]
	var spec: Array = SURFACES[surface_name]
	var m: Material
	if ResourceLoader.exists(spec[0]):
		var sm := ShaderMaterial.new()
		sm.shader = SurfaceShader
		sm.set_shader_parameter("albedo_tex", load(spec[0]))
		sm.set_shader_parameter("tile", spec[1])
		sm.set_shader_parameter("uv_rect", spec[2])
		sm.set_shader_parameter("tint", spec[3] * tint)
		sm.set_shader_parameter("roughness_value", spec[4])
		sm.set_shader_parameter("metallic_value", spec[5])
		m = sm
	else:
		push_warning("[Malort] game texture missing, using a plain colour: " + spec[0])
		var plain := StandardMaterial3D.new()
		plain.albedo_color = spec[3] * tint * 0.5
		m = plain
	_cache[key] = m
	return m


## A box of a SURFACES material. Returns the mesh.
func slab(parent: Node, size: Vector3, pos: Vector3, surface_name: String, tint: Color = Color.WHITE) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _add(parent, mesh, surface(surface_name, tint), pos)


func _add(parent: Node, mesh: Mesh, mat: Material, pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _cylinder(parent: Node, radius: float, height: float, pos: Vector3, mat: Material, sides: int = 10) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 1
	return _add(parent, mesh, mat, pos)


func _glow(key: String, color: Color, energy: float) -> StandardMaterial3D:
	if not _cache.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = energy
		_cache[key] = m
	return _cache[key]


func _brass() -> StandardMaterial3D:
	if not _cache.has("brass"):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.78, 0.6, 0.3)
		m.metallic = 0.6
		m.roughness = 0.35
		m.emission_enabled = true  # no reflections in a dim bar: a touch of glow keeps it brass
		m.emission = Color(0.6, 0.42, 0.15)
		m.emission_energy_multiplier = 0.15
		_cache["brass"] = m
	return _cache["brass"]


# --- The game's props ------------------------------------------------------------------------------

## One of GAME_PROPS, standing on `pos`, scaled to `height` metres tall and turned `yaw` degrees.
## Null (with a warning) if the game no longer has it.
func game_prop(prop_name: String, parent: Node, pos: Vector3, height: float, yaw: float = 0.0) -> Node3D:
	var spec: Array = GAME_PROPS[prop_name]
	var source := _game_mesh(spec[0], spec[1])
	if source == null:
		return null
	# Its transform within the model, then scaled and moved so it stands centred on the origin.
	var xf := source.transform
	var up: Node = source.get_parent()
	while up != null and up != _models[spec[0]]:
		xf = (up as Node3D).transform * xf
		up = up.get_parent()
	var box: AABB = xf * source.get_aabb()
	var s := height / maxf(box.size.y, 0.001)
	var mi := MeshInstance3D.new()
	mi.mesh = source.mesh
	for i in source.mesh.get_surface_count():
		mi.set_surface_override_material(i, source.get_active_material(i))
	mi.transform = Transform3D(Basis.from_scale(Vector3.ONE * s), -Vector3(box.get_center().x, box.position.y, box.get_center().z) * s) * xf
	var holder := Node3D.new()
	holder.name = prop_name
	holder.position = pos
	holder.rotation_degrees.y = yaw
	holder.add_child(mi)
	parent.add_child(holder)
	return holder


## A copy of one part of a game model: `node_name` and everything under it, posed as in the model,
## scaled so its longest side is `length` and centred on the returned holder. The copied pieces keep
## their names (find_child), so they can be animated. `orient` turns the model inside the holder (say,
## so a gun's barrel runs along -Z, the way look_at points). null (with a warning) if the model lost it.
func game_part(model_path: String, node_name: String, parent: Node, length: float, orient := Basis.IDENTITY) -> Node3D:
	var source := _game_node(model_path, node_name)
	if not source is Node3D:
		return null
	var xf := Transform3D.IDENTITY  # the part's transform within the model
	var up: Node = source
	while up != null and up != _models[model_path]:
		xf = (up as Node3D).transform * xf
		up = up.get_parent()
	var copy: Node3D = source.duplicate()
	copy.transform = xf
	var boxes: Array = []
	_mesh_boxes(copy, Transform3D.IDENTITY, boxes)
	if boxes.is_empty():
		return null
	var box: AABB = boxes[0]
	for b in boxes:
		box = box.merge(b)
	var s := length / maxf(maxf(box.size.x, box.size.y), maxf(box.size.z, 0.001))
	var inner := Node3D.new()
	inner.name = "Model"
	inner.transform = Transform3D(orient, Vector3.ZERO) * Transform3D(Basis.from_scale(Vector3.ONE * s), -box.get_center() * s)
	inner.add_child(copy)
	var holder := Node3D.new()
	holder.name = node_name.replace(" ", "_")
	holder.add_child(inner)
	parent.add_child(holder)
	return holder


func _mesh_boxes(node: Node, parent_xf: Transform3D, out: Array) -> void:
	var xf := parent_xf * (node as Node3D).transform if node is Node3D else parent_xf
	if node is MeshInstance3D and (node as MeshInstance3D).mesh:
		out.append(xf * (node as MeshInstance3D).get_aabb())
	for child in node.get_children():
		_mesh_boxes(child, xf, out)


func _game_mesh(model_path: String, node_name: String) -> MeshInstance3D:
	var found := _game_node(model_path, node_name)
	if found != null and not found is MeshInstance3D:
		push_warning("[Malort] game prop isn't a mesh, skipped: %s in %s" % [node_name, model_path])
		return null
	return found


func _game_node(model_path: String, node_name: String) -> Node:
	if not _models.has(model_path):
		_models[model_path] = load(model_path).instantiate() if ResourceLoader.exists(model_path) else null
	var model: Node = _models[model_path]
	var found: Node = model.find_child(node_name, true, false) if model else null
	if found == null:
		push_warning("[Malort] game prop missing, skipped: %s in %s" % [node_name, model_path])
	return found


# --- Bar pieces ------------------------------------------------------------------------------------

## A bar counter `size` big standing on `pos` (its base, centred), served from -z: corrugated
## front, a dark plank top with a steel edge, and a brass foot rail along the +z side.
func counter(parent: Node, size: Vector3, pos: Vector3, rail: bool = true) -> void:
	slab(parent, Vector3(size.x, size.y - 0.05, size.z), pos + Vector3(0, (size.y - 0.05) / 2.0, 0), "corrugated", Color(0.75, 0.62, 0.55))
	slab(parent, Vector3(size.x + 0.01, 0.1, size.z + 0.01), pos + Vector3(0, 0.05, 0), "dark_steel")  # kick plate
	slab(parent, Vector3(size.x + 0.1, 0.05, size.z + 0.12), pos + Vector3(0, size.y - 0.025, 0), "dark_planks")
	slab(parent, Vector3(size.x + 0.1, 0.02, 0.02), pos + Vector3(0, size.y - 0.03, size.z / 2.0 + 0.065), "steel")
	if rail:
		var bar := _cylinder(parent, 0.022, size.x, pos + Vector3(0, 0.16, size.z / 2.0 + 0.12), _brass())
		bar.rotation.z = PI / 2.0
		for i in int(size.x / 1.2) + 1:
			var x := -size.x / 2.0 + 0.1 + (size.x - 0.2) * i / maxf(int(size.x / 1.2), 1)
			slab(parent, Vector3(0.03, 0.03, 0.13), pos + Vector3(x, 0.16, size.z / 2.0 + 0.06), "dark_steel")


## A back bar against a wall, `width` wide and `height` tall, its base centred on `pos`, facing +z:
## a cabinet, then backlit shelves of bottles in front of a warm glowing back panel.
func back_bar(parent: Node, width: float, pos: Vector3, height: float = 2.3, seed_value: int = 1,
		cabinet_bottles: bool = true) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value  # the same shelves on every peer
	var node := Node3D.new()
	node.name = "BackBar"
	node.position = pos
	parent.add_child(node)
	slab(node, Vector3(width, 0.92, 0.42), Vector3(0, 0.46, 0.0), "rust", Color(0.6, 0.5, 0.45))
	slab(node, Vector3(width + 0.04, 0.04, 0.46), Vector3(0, 0.94, 0.0), "dark_planks")
	# The glowing back panel, framed in steel.
	var shelves_from := 1.0
	_add(node, _box(Vector3(width, height - shelves_from - 0.1, 0.02)), _glow("backlight", Color(0.55, 0.3, 0.12), 0.9),
		Vector3(0, (height + shelves_from - 0.1) / 2.0, -0.18))
	slab(node, Vector3(width + 0.1, 0.12, 0.34), Vector3(0, height - 0.06, -0.03), "rust", Color(0.55, 0.45, 0.4))  # crown
	var posts := maxi(2, int(width / 1.6) + 1)
	for i in posts:
		slab(node, Vector3(0.06, height - shelves_from, 0.3), Vector3(-width / 2.0 + width * i / (posts - 1), (height + shelves_from) / 2.0, -0.05),
			"dark_steel")
	# Shelves, each lit from underneath, and the bottles on them (and on the cabinet).
	var levels: Array = [0.96] if cabinet_bottles else []
	var y := shelves_from + 0.32
	while y < height - 0.35:
		levels.append(y)
		y += 0.36
	for level in levels:
		if level > 0.96:
			slab(node, Vector3(width, 0.03, 0.26), Vector3(0, level - 0.015, -0.05), "dark_planks")
			_add(node, _box(Vector3(width, 0.012, 0.02)), _glow("shelf_light", WARM, 3.0), Vector3(0, level - 0.04, 0.06))
		var x := -width / 2.0 + 0.08
		while x < width / 2.0 - 0.06:
			if rng.randf() < 0.85:
				var bottle: Node3D = props.liquor_bottle(node, rng.randi_range(0, 5))
				bottle.position = Vector3(x, level, -0.06 + rng.randf_range(-0.04, 0.04) + (0.08 if level <= 0.96 else 0.0))
			x += rng.randf_range(0.09, 0.14)
	var glow := OmniLight3D.new()
	glow.position = Vector3(0, height * 0.6, 0.5)
	glow.light_color = WARM
	glow.light_energy = 0.8
	glow.omni_range = maxf(2.5, width * 0.5)
	node.add_child(glow)


## A neon sign: glowing `text` on a dark steel backing, facing +z, centred on `pos`.
func neon(parent: Node, text: String, pos: Vector3, color: Color, letter_h: float = 0.3) -> Node3D:
	var node := Node3D.new()
	node.name = "Neon"
	node.position = pos
	parent.add_child(node)
	var l := Label3D.new()
	l.text = text
	l.font = _neon_font()
	l.font_size = 96
	l.pixel_size = letter_h / 96.0
	l.modulate = Color(color.r * 3.0, color.g * 3.0, color.b * 3.0)  # over 1: it blooms
	l.outline_size = 18
	l.outline_modulate = Color(color.r * 0.9, color.g * 0.9, color.b * 0.9, 0.55)
	l.shaded = false
	l.double_sided = false
	l.position.z = 0.03
	node.add_child(l)
	var width := letter_h * 0.62 * text.length() + letter_h * 0.6
	slab(node, Vector3(width, letter_h * 1.5, 0.03), Vector3.ZERO, "dark_steel")
	var light := OmniLight3D.new()
	light.position.z = 0.35
	light.light_color = color
	light.light_energy = 0.9
	light.omni_range = maxf(2.0, width * 1.2)
	node.add_child(light)
	return node


func _neon_font() -> Font:
	if not _cache.has("neon_font"):
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Segoe Script", "Brush Script MT", "Impact"])
		f.font_weight = 700
		_cache["neon_font"] = f
	return _cache["neon_font"]


## An industrial pendant lamp hanging `drop` metres below `pos`, with its light.
func pendant_lamp(parent: Node, pos: Vector3, drop: float, energy: float = 1.2, light_range: float = 3.0) -> void:
	var node := Node3D.new()
	node.name = "Lamp"
	node.position = pos
	parent.add_child(node)
	_cylinder(node, 0.006, drop, Vector3(0, -drop / 2.0, 0), surface("dark_steel"), 6)
	if not _cache.has("lamp_shade"):
		_cache["lamp_shade"] = props.lathe(PackedVector2Array([
			Vector2(0.0, 0.0), Vector2(0.035, 0.0), Vector2(0.04, -0.03), Vector2(0.17, -0.16), Vector2(0.175, -0.175),
			Vector2(0.165, -0.175), Vector2(0.03, -0.04), Vector2(0.0, -0.04),
		]), 12)
	_add(node, _cache["lamp_shade"], surface("dark_steel", Color(0.9, 0.75, 0.6)), Vector3(0, -drop, 0))
	var bulb := SphereMesh.new()
	bulb.radius = 0.04
	bulb.height = 0.08
	bulb.radial_segments = 10
	bulb.rings = 5
	_add(node, bulb, _glow("bulb", Color(1.0, 0.8, 0.5), 5.0), Vector3(0, -drop - 0.12, 0))
	var light := OmniLight3D.new()
	light.position.y = -drop - 0.15
	light.light_color = WARM
	light.light_energy = energy
	light.omni_range = light_range
	node.add_child(light)


## A bar stool on `pos`: a steel pole and foot ring, a red leather seat.
func stool(parent: Node, pos: Vector3, seat_h: float = 0.75) -> void:
	var node := Node3D.new()
	node.name = "Stool"
	node.position = pos
	parent.add_child(node)
	var steel := surface("steel")
	_cylinder(node, 0.16, 0.025, Vector3(0, 0.0125, 0), steel, 12)
	_cylinder(node, 0.025, seat_h - 0.05, Vector3(0, (seat_h - 0.05) / 2.0, 0), steel, 8)
	var ring := TorusMesh.new()
	ring.inner_radius = 0.13
	ring.outer_radius = 0.15
	ring.rings = 12
	ring.ring_segments = 6
	_add(node, ring, steel, Vector3(0, seat_h * 0.4, 0))
	if not _cache.has("stool_seat"):
		_cache["stool_seat"] = props.lathe(PackedVector2Array([
			Vector2(0, 0), Vector2(0.15, 0), Vector2(0.17, 0.025), Vector2(0.17, 0.05), Vector2(0.15, 0.07), Vector2(0, 0.075),
		]), 12)
		var leather := StandardMaterial3D.new()
		leather.albedo_color = Color(0.42, 0.08, 0.06)
		leather.roughness = 0.55
		_cache["leather"] = leather
	_add(node, _cache["stool_seat"], _cache["leather"], Vector3(0, seat_h - 0.06, 0))


## A steel beer keg standing on `pos` (on its side if `lying`).
func keg(parent: Node, pos: Vector3, lying: bool = false) -> Node3D:
	if not _cache.has("keg"):
		_cache["keg"] = props.lathe(PackedVector2Array([
			Vector2(0, 0), Vector2(0.17, 0), Vector2(0.19, 0.015), Vector2(0.19, 0.06), Vector2(0.205, 0.075),
			Vector2(0.205, 0.1), Vector2(0.2, 0.12), Vector2(0.21, 0.3), Vector2(0.2, 0.48), Vector2(0.205, 0.5),
			Vector2(0.205, 0.525), Vector2(0.19, 0.54), Vector2(0.19, 0.585), Vector2(0.17, 0.6), Vector2(0.05, 0.6),
			Vector2(0.05, 0.63), Vector2(0, 0.63),
		]), 14)
	var node := Node3D.new()
	node.name = "Keg"
	node.position = pos
	parent.add_child(node)
	var k := _add(node, _cache["keg"], surface("steel", Color(0.95, 0.92, 0.9)))
	if lying:
		k.rotation.z = PI / 2.0
		k.position = Vector3(0.3, 0.205, 0)
	return node


## A strip of yellow and black hazard stripes (floor paint), `size` big, centred on `pos`.
func hazard(parent: Node, size: Vector3, pos: Vector3) -> void:
	if not _cache.has("hazard"):
		var img := Image.create(64, 64, true, Image.FORMAT_RGBA8)
		for y in 64:
			for x in 64:
				var on := ((x + y) / 16) % 2 == 0
				img.set_pixel(x, y, Color(0.85, 0.65, 0.1) if on else Color(0.08, 0.07, 0.06))
		img.generate_mipmaps()
		var sm := ShaderMaterial.new()
		sm.shader = SurfaceShader
		sm.set_shader_parameter("albedo_tex", ImageTexture.create_from_image(img))
		sm.set_shader_parameter("tile", 0.5)
		sm.set_shader_parameter("tint", Color(0.85, 0.82, 0.78))
		_cache["hazard"] = sm
	_add(parent, _box(size), _cache["hazard"], pos)


## A pipe from `a` to `b`, with wall brackets every so often.
func pipe(parent: Node, a: Vector3, b: Vector3, radius: float = 0.05, bracket_every: float = 1.2) -> void:
	var length := a.distance_to(b)
	var mid := (a + b) / 2.0
	var p := _cylinder(parent, radius, length, mid, surface("rust"), 10)
	var dir := (b - a).normalized()
	p.basis = Basis(Quaternion(Vector3.UP, dir)) if absf(dir.dot(Vector3.UP)) < 0.999 else Basis.IDENTITY
	for i in int(length / bracket_every) + 1:
		var at := a.lerp(b, (i + 0.5) / (int(length / bracket_every) + 1))
		var collar := _cylinder(parent, radius * 1.35, 0.04, at, surface("dark_steel"), 10)
		collar.basis = p.basis


func _box(size: Vector3) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh
