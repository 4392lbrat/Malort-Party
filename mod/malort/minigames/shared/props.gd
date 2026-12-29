extends Node
## Props built in code in the style of the game's own (the gun-building game's glue bottle and parts):
## chunky shapes with few sides and bevelled edges, and bold printed labels with grime on them.
## Every minigame has one (malort_minigame.props). Each item's origin is its base, centred.
##
## Labels are painted once into a SubViewport, then copied into a mipmapped texture.

const LABEL_FONTS := ["Impact", "Arial Black", "Arial"]
const LABEL_SHARE := 0.4  # bottle labels fill this middle share of their texture's width

## The pint (Steady Pour). Heights are from the bottom of the glass.
const PINT_H := 0.42
const PINT_BOTTOM_R := 0.066
const PINT_R := 0.084  # at the rim
const PINT_BULGE := 0.009  # extra radius at the bulge
const PINT_BULGE_AT := 0.86  # share of the height
const PINT_STEPS := [0.0, 0.25, 0.5, 0.72, 0.78, 0.82, 0.86, 0.9, 0.94, 1.0]  # profile samples (shares)
const GLASS_WALL := 0.008
const GLASS_BASE := 0.035  # solid glass under the beer

const BOTTLE_H := 0.45
const BOTTLE_R := 0.068
const MATCHBOX := Vector3(0.24, 0.075, 0.16)

var _cache: Dictionary = {}  # name -> Mesh, Material or Texture2D
var _font: SystemFont


func _ready() -> void:
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(LABEL_FONTS)
	_font.font_weight = 800


# --- Items -----------------------------------------------------------------------------------------

## A nonic pint (Steady Pour): it tapers up to a bulge just below a gold rim, with a heavy base and a
## printed badge front and back. Empty: fill it with pint_fill() meshes.
func pint_glass(parent: Node) -> Node3D:
	var node := _node(parent, "PintGlass")
	var w := GLASS_WALL
	var outer := PackedVector2Array([Vector2(0, 0), Vector2(PINT_BOTTOM_R - 0.006, 0), Vector2(PINT_BOTTOM_R, 0.006)])
	for t in PINT_STEPS.slice(1):
		outer.append(Vector2(pint_radius(t * PINT_H), t * PINT_H))
	var inside := PackedVector2Array()
	for i in range(PINT_STEPS.size() - 1, -1, -1):
		var y: float = PINT_STEPS[i] * PINT_H
		if y > GLASS_BASE:
			inside.append(Vector2(pint_radius(y) - w, y))
	inside.append_array(PackedVector2Array([Vector2(pint_radius(GLASS_BASE) - w, GLASS_BASE), Vector2(0, GLASS_BASE)]))
	outer.append_array(inside)
	_add(node, lathe(outer, 14), glass_material())
	# The heavy base, frostier, in flat facets.
	_add(node, lathe(PackedVector2Array([
		Vector2(0, 0.002), Vector2(PINT_BOTTOM_R - 0.003, 0.002), Vector2(PINT_BOTTOM_R - 0.002, GLASS_BASE - 0.004),
		Vector2(0, GLASS_BASE - 0.002),
	]), 14, false), _material("glass_edge", Color(0.9, 0.97, 1.0), 0.5, 0.05))
	# A gold band round the rim.
	var rim := PINT_H - 0.014
	_add(node, lathe(PackedVector2Array([
		Vector2(pint_radius(rim) + 0.0015, rim), Vector2(pint_radius(PINT_H) + 0.0015, PINT_H + 0.001),
		Vector2(pint_radius(PINT_H) - w, PINT_H + 0.001),
	]), 14), _gold())
	# The badge, front and back, on the straight part of the taper.
	var y0 := PINT_H * 0.26
	var y1 := PINT_H * 0.7
	_add(node, lathe(PackedVector2Array([
		Vector2(pint_radius(y0) + 0.0015, y0), Vector2(pint_radius(y1) + 0.0015, y1),
	]), 14, true, 2.0), _label_material("pint_badge", Vector2i(512, 384), _paint_pint_badge))
	return node


## Outer radius of the pint at height y (from its bottom).
static func pint_radius(y: float) -> float:
	var t := clampf(y / PINT_H, 0.0, 1.0)
	var bump := clampf(1.0 - absf(t - PINT_BULGE_AT) / 0.08, 0.0, 1.0)
	return lerpf(PINT_BOTTOM_R, PINT_R, t) + PINT_BULGE * smoothstep(0.0, 1.0, bump)


## What fills a pint between heights y0 and y1: beer, or (dome > 0) a head of foam with a lumpy
## rounded top that far above y1. Above the rim it mushrooms over the edge.
static func pint_fill(y0: float, y1: float, dome: float = 0.0) -> ArrayMesh:
	var points := PackedVector2Array([Vector2(0, y0), Vector2(_fill_radius(y0), y0)])
	for t in PINT_STEPS:
		var y: float = t * PINT_H
		if y > y0 + 0.001 and y < y1 - 0.001:
			points.append(Vector2(_fill_radius(y), y))
	var r := _fill_radius(y1)
	points.append(Vector2(r, y1))
	if dome > 0.0:
		points.append_array(PackedVector2Array([Vector2(r * 0.75, y1 + dome * 0.65), Vector2(r * 0.4, y1 + dome * 0.92)]))
	points.append(Vector2(0, y1 + dome))
	return lathe(points, 12, dome <= 0.0)


static func _fill_radius(y: float) -> float:
	return pint_radius(y) - GLASS_WALL - 0.001 if y <= PINT_H else pint_radius(PINT_H) + 0.003


func beer_material() -> StandardMaterial3D:
	if not _cache.has("beer"):
		var m := StandardMaterial3D.new()  # no rim light: it would wash the colour out
		m.albedo_color = Color(0.92, 0.55, 0.1, 0.92)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 0.2
		m.emission_enabled = true
		m.emission = Color(0.9, 0.5, 0.1)
		m.emission_energy_multiplier = 0.15
		_cache["beer"] = m
	return _cache["beer"]


func foam_material() -> StandardMaterial3D:
	return _textured("foam", Color(1.0, 0.97, 0.88), 0.9)


## Bubbles rising through beer: place it at the bottom of the beer and set how high they rise
## with set_bubbles().
func bubbles(parent: Node) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var dot := SphereMesh.new()
	dot.radius = 0.0025
	dot.height = 0.005
	dot.radial_segments = 6
	dot.rings = 3
	p.mesh = dot
	p.material_override = _material("bubble", Color(1.0, 0.95, 0.8), 0.7, 0.1)
	p.amount = 28
	p.lifetime = 1.2
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(0.035, 0.004, 0.035)
	p.direction = Vector3.UP
	p.spread = 4.0
	p.gravity = Vector3.ZERO
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.4
	parent.add_child(p)
	return p


## A one-off puff of smoke at the parent's origin (grey gun smoke unless `tint` is given); it frees itself.
func smoke_puff(parent: Node, amount: int, tint: Color = Color(0.75, 0.72, 0.68)) -> void:
	var p := CPUParticles3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.09, 0.09)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	quad.material = mat
	p.mesh = quad
	p.amount = amount
	p.lifetime = 1.4
	p.one_shot = true
	p.explosiveness = 0.8
	p.direction = Vector3.UP
	p.spread = 60.0
	p.initial_velocity_min = 0.1
	p.initial_velocity_max = 0.4
	p.gravity = Vector3(0, 0.35, 0)
	p.scale_amount_min = 0.8
	p.scale_amount_max = 2.2
	var ramp := Gradient.new()
	ramp.colors = PackedColorArray([Color(tint, 0.75), Color(tint * 0.66, 0.0)])
	p.color_ramp = ramp
	parent.add_child(p)
	p.emitting = true
	get_tree().create_timer(2.0).timeout.connect(p.queue_free)


static func set_bubbles(p: CPUParticles3D, rise: float) -> void:
	p.emitting = rise > 0.02
	p.initial_velocity_min = rise * 0.6 / p.lifetime
	p.initial_velocity_max = rise * 0.9 / p.lifetime


## A heavy dimpled beer mug with its handle on -x (Slide the Glass), filled to `fill` with `liquid`.
func mug(parent: Node, height: float, radius: float, fill: float, liquid: Material) -> Node3D:
	var node := _node(parent, "Mug")
	var w := 0.012
	var b := 0.035
	var glass := glass_material()
	_add(node, lathe(PackedVector2Array([
		Vector2(0, 0), Vector2(radius - 0.008, 0), Vector2(radius, 0.008), Vector2(radius, height - 0.006),
		Vector2(radius - 0.004, height), Vector2(radius - w, height), Vector2(radius - w, b), Vector2(0, b),
	]), 10, false), glass)  # flat facets: the dimples
	_add(node, lathe(PackedVector2Array([
		Vector2(0, 0.003), Vector2(radius - 0.006, 0.003), Vector2(radius - 0.006, b - 0.003), Vector2(0, b - 0.003),
	]), 10, false), _material("glass_edge", Color(0.9, 0.97, 1.0), 0.45, 0.05))
	var top := b + (height - b) * fill
	_add(node, lathe(PackedVector2Array([
		Vector2(0, b), Vector2(radius - w - 0.002, b), Vector2(radius - w - 0.002, top), Vector2(0, top),
	]), 10, false), liquid)
	# The handle: three chunky bars.
	var t := 0.026
	var reach := 0.065
	for bar in [[Vector3(-radius - reach / 2.0 + 0.004, height * 0.82, 0), Vector3(reach, t, t)],
			[Vector3(-radius - reach / 2.0 + 0.004, height * 0.25, 0), Vector3(reach, t, t)],
			[Vector3(-radius - reach + t / 2.0, height * 0.535, 0), Vector3(t, height * 0.57 + t, t)]]:
		var handle := _add(node, _beveled_box(), glass)
		handle.position = bar[0]
		handle.scale = bar[1]
	return node


## A vodka bottle in frosted blue glass: white front and back labels, a red screw cap.
func vodka_bottle(parent: Node) -> Node3D:
	var node := _node(parent, "VodkaBottle")
	var r := BOTTLE_R
	_add(node, lathe(PackedVector2Array([
		Vector2(0, 0), Vector2(r - 0.01, 0), Vector2(r, 0.012), Vector2(r, 0.27), Vector2(r - 0.008, 0.3),
		Vector2(0.04, 0.34), Vector2(0.023, 0.365), Vector2(0.022, 0.4), Vector2(0.027, 0.402),
		Vector2(0.027, 0.412), Vector2(0, 0.412),
	]), 10), _material("bottle_glass", Color(0.5, 0.75, 1.0), 0.6, 0.25))
	var label := _add(node, lathe(PackedVector2Array([Vector2(r + 0.002, 0.07), Vector2(r + 0.002, 0.23)]), 10, true, 2.0),
		_label_material("vodka_label", Vector2i(512, 384), _paint_vodka_label))
	label.rotation.y = PI / 2.0  # a label faces +z and -z
	var cap := _add(node, lathe(PackedVector2Array([
		Vector2(0, 0.405), Vector2(0.027, 0.405), Vector2(0.027, BOTTLE_H - 0.008), Vector2(0.022, BOTTLE_H), Vector2(0, BOTTLE_H),
	]), 8, false), _textured("cap", Color(0.8, 0.1, 0.08), 0.4))
	cap.rotation.y = PI / 8.0
	return node


## Back-bar bottles: [profile (radius, height from the base), sides, glass colour, label (index into
## LIQUOR_LABELS, or -1), label band (bottom, top), cap colour]. All made up.
const LIQUORS := [
	[[[0.0, 0.0], [0.052, 0.0], [0.057, 0.008], [0.057, 0.2], [0.05, 0.225], [0.02, 0.25], [0.016, 0.3]], 4,
		Color(0.75, 0.42, 0.1), 0, [0.05, 0.17], Color(0.12, 0.1, 0.08)],  # square whiskey
	[[[0.0, 0.0], [0.034, 0.0], [0.037, 0.006], [0.037, 0.19], [0.03, 0.23], [0.015, 0.26], [0.014, 0.31]], 12,
		Color(0.15, 0.35, 0.16), 1, [0.06, 0.15], Color(0.55, 0.1, 0.12)],  # wine
	[[[0.0, 0.0], [0.046, 0.0], [0.05, 0.008], [0.05, 0.15], [0.042, 0.18], [0.019, 0.2], [0.018, 0.24]], 10,
		Color(0.35, 0.18, 0.07), 2, [0.035, 0.12], Color(0.8, 0.62, 0.25)],  # rum
	[[[0.0, 0.0], [0.042, 0.0], [0.046, 0.008], [0.046, 0.21], [0.034, 0.24], [0.017, 0.255], [0.016, 0.29]], 6,
		Color(0.55, 0.75, 0.85), 3, [0.06, 0.16], Color(0.15, 0.3, 0.55)],  # gin
	[[[0.0, 0.0], [0.028, 0.0], [0.031, 0.006], [0.031, 0.12], [0.022, 0.16], [0.012, 0.19], [0.012, 0.22]], 10,
		Color(0.3, 0.16, 0.05), 4, [0.03, 0.09], Color(0.75, 0.7, 0.6)],  # beer
	[[[0.0, 0.0], [0.034, 0.0], [0.037, 0.008], [0.037, 0.22], [0.03, 0.25], [0.015, 0.27], [0.014, 0.32]], 10,
		Color(0.85, 0.72, 0.3), 5, [0.07, 0.18], Color(0.85, 0.12, 0.1)],  # malort
]
## [name, small print, paper, ink, stripe]
const LIQUOR_LABELS := [
	["OLD RUST", "BLENDED WHISKEY", Color(0.93, 0.87, 0.7), Color(0.15, 0.1, 0.06), Color(0.6, 0.12, 0.08)],
	["BOILER\nROOM", "RED WINE", Color(0.92, 0.9, 0.84), Color(0.45, 0.06, 0.1), Color(0.3, 0.3, 0.3)],
	["FURNACE", "DARK RUM", Color(0.15, 0.12, 0.1), Color(0.95, 0.75, 0.3), Color(0.8, 0.5, 0.15)],
	["No.9", "SHIFT GIN", Color(0.95, 0.95, 0.95), Color(0.1, 0.2, 0.45), Color(0.6, 0.75, 0.85)],
	["SMOKE\nSTACK", "LAGER", Color(0.85, 0.15, 0.1), Color(0.98, 0.95, 0.85), Color(0.98, 0.95, 0.85)],
	["MALORT", "BITTER LIQUEUR", Color(0.95, 0.92, 0.8), Color(0.12, 0.2, 0.45), Color(0.85, 0.65, 0.2)],
]


## A bottle from LIQUORS, origin at its base.
func liquor_bottle(parent: Node, style: int) -> Node3D:
	var spec: Array = LIQUORS[style % LIQUORS.size()]
	var node := _node(parent, "Bottle")
	var key := "liquor%d" % style
	if not _cache.has(key):
		var points := PackedVector2Array()
		for p in spec[0]:
			points.append(Vector2(p[0], p[1]))
		points.append(Vector2(0.0, points[points.size() - 1].y))
		var flat: bool = spec[1] <= 6
		var glass := _material(key + "_glass", spec[2], 0.8, 0.15)
		glass.emission_enabled = true  # lit from behind on the back bar
		glass.emission = spec[2]
		glass.emission_energy_multiplier = 0.35
		var top: float = points[points.size() - 1].y
		var neck: float = spec[0][spec[0].size() - 1][0]
		_cache[key] = [lathe(points, spec[1], not flat),
			lathe(PackedVector2Array([Vector2(0, top - 0.004), Vector2(neck + 0.003, top - 0.004),
				Vector2(neck + 0.003, top + 0.02), Vector2(0, top + 0.02)]), 8, false),
			_material(key + "_cap", spec[5], 1.0, 0.4)]
		var band: Array = spec[4]
		var r: float = spec[0][3][0]
		if flat:
			# A flat label on the front face (the painted label fills the middle LABEL_SHARE of it).
			var q := QuadMesh.new()
			q.size = Vector2(2.0 * r * sin(PI / spec[1]) * 0.9 / LABEL_SHARE, band[1] - band[0])
			q.center_offset = Vector3(0, (band[0] + band[1]) / 2.0, r * cos(PI / spec[1]) + 0.002)
			_cache[key + "_label"] = q
		else:
			_cache[key + "_label"] = lathe(PackedVector2Array([Vector2(r + 0.002, band[0]), Vector2(r + 0.002, band[1])]), spec[1])
	var parts: Array = _cache[key]
	var sides: int = spec[1]
	# Flat-sided bottles turn a face to +z (the front); round ones turn their label's middle there.
	_add(node, parts[0], _cache[key + "_glass"]).rotation.y = 3.0 * PI / sides - PI / 2.0 if sides <= 6 else 0.0
	_add(node, parts[1], parts[2])
	var label := _add(node, _cache[key + "_label"], _label_material("liquor_label%d" % spec[3], Vector2i(512, 256),
		_paint_liquor_label.bind(spec[3])))
	label.rotation.y = 0.0 if sides <= 6 else PI / 2.0
	return node


## A big box of matches: a printed yellow sleeve with striker sides, the drawer pushed out at +x
## showing a row of red heads.
func matchbox(parent: Node) -> Node3D:
	var node := _node(parent, "Matchbox")
	var size := MATCHBOX
	var sleeve := _add(node, _beveled_box(), _textured("sleeve", Color(0.95, 0.72, 0.12), 0.0))
	sleeve.position = Vector3(-0.02, size.y / 2.0, 0)
	sleeve.scale = Vector3(size.x - 0.04, size.y, size.z)
	var top := _add(node, _quad(), _label_material("matches_label", Vector2i(512, 336), _paint_matches_label))
	top.position = Vector3(-0.02, size.y + 0.0015, 0)
	top.scale = Vector3(size.x - 0.05, 1, size.z - 0.012)
	var bottom := _add(node, _quad(), _label_material("matches_label", Vector2i(512, 336), _paint_matches_label))
	bottom.position = Vector3(-0.02, -0.0015, 0)
	bottom.rotation.x = PI
	bottom.scale = top.scale
	var striker := _textured("striker", Color(0.32, 0.18, 0.12), 0.0)
	for side in [-1.0, 1.0]:
		var strip := _add(node, _beveled_box(), striker)
		strip.position = Vector3(-0.02, size.y / 2.0, side * (size.z / 2.0 + 0.001))
		strip.scale = Vector3(size.x - 0.07, size.y * 0.6, 0.004)
	# The drawer, pulled out at +x, and the matches in it.
	var tray := _textured("tray", Color(0.9, 0.82, 0.62), 0.0)
	var drawer := _add(node, _beveled_box(), tray)
	drawer.position = Vector3(size.x / 2.0 - 0.03, 0.01, 0)
	drawer.scale = Vector3(0.1, 0.012, size.z - 0.014)
	var end := _add(node, _beveled_box(), tray)
	end.position = Vector3(size.x / 2.0 + 0.016, size.y / 2.0 - 0.006, 0)
	end.scale = Vector3(0.008, size.y - 0.016, size.z - 0.014)
	var wood := _material("match_wood", Color(0.93, 0.8, 0.55), 1.0, 0.0)
	var head := _material("match_head", Color(0.8, 0.08, 0.06), 1.0, 0.0)
	for i in 6:
		var z := (i - 2.5) * 0.022
		var y := 0.03 + (i % 2) * 0.014
		var stick := _add(node, _beveled_box(), wood)
		stick.position = Vector3(size.x / 2.0 - 0.06, y, z)
		stick.scale = Vector3(0.12, 0.01, 0.01)
		var tip := _add(node, _beveled_box(), head)
		tip.position = Vector3(size.x / 2.0, y, z)
		tip.scale = Vector3(0.022, 0.016, 0.016)
	return node


# --- Materials ------------------------------------------------------------------------------------

func glass_material() -> StandardMaterial3D:
	var m := _material("glass", Color(0.85, 0.95, 1.0), 0.15, 0.05)
	m.render_priority = -1  # drawn before what's in it, so it doesn't fog the drink
	return m


func _gold() -> StandardMaterial3D:
	if not _cache.has("gold"):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(1.0, 0.8, 0.35)
		m.metallic = 0.35
		m.roughness = 0.35
		m.emission_enabled = true  # no reflections in a dim bar: a little glow keeps it gold
		m.emission = Color(1.0, 0.7, 0.25)
		m.emission_energy_multiplier = 0.25
		_cache["gold"] = m
	return _cache["gold"]


func _material(key: String, color: Color, alpha: float, roughness: float) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color, alpha)
	m.roughness = roughness
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.metallic_specular = 1.0
		m.rim_enabled = true
		m.rim = 0.6
		m.rim_tint = 1.0
	_cache[key] = m
	return m


## An opaque material with grime on it.
func _textured(key: String, color: Color, roughness: float) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.albedo_texture = _grime_texture()
	m.roughness = maxf(roughness, 0.6)
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * 6.0
	_cache[key] = m
	return m


func _grime_texture() -> Texture2D:
	if _cache.has("grime_tex"):
		return _cache["grime_tex"]
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.06
	noise.fractal_octaves = 4
	var img := Image.create(128, 128, true, Image.FORMAT_RGBA8)
	for y in 128:
		for x in 128:
			var n := noise.get_noise_2d(x, y) * 0.5 + 0.5
			var v := lerpf(0.62, 1.0, smoothstep(0.25, 0.7, n))
			img.set_pixel(x, y, Color(v, v * 0.97, v * 0.92))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["grime_tex"] = tex
	return tex


## Dark blotches to paint over a label: transparent where clean.
func _grime_overlay() -> Texture2D:
	if _cache.has("grime_overlay"):
		return _cache["grime_overlay"]
	var noise := FastNoiseLite.new()
	noise.seed = 3
	noise.frequency = 0.045
	noise.fractal_octaves = 5
	var img := Image.create(160, 100, false, Image.FORMAT_RGBA8)
	for y in 100:
		for x in 160:
			var n := noise.get_noise_2d(x, y) * 0.5 + 0.5
			img.set_pixel(x, y, Color(0.22, 0.16, 0.1, smoothstep(0.45, 0.85, n) * 0.55))
	var tex := ImageTexture.create_from_image(img)
	_cache["grime_overlay"] = tex
	return tex


## A label painted by `paint` (called with the canvas Node2D and its size), with transparent margins.
func _label_material(key: String, size: Vector2i, paint: Callable) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	m.alpha_scissor_threshold = 0.5
	m.roughness = 0.75
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	var vp := SubViewport.new()
	vp.size = size
	vp.disable_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var canvas := Node2D.new()
	canvas.draw.connect(func() -> void: paint.call(canvas, Vector2(size)))
	vp.add_child(canvas)
	add_child(vp)
	m.albedo_texture = vp.get_texture()
	_bake.call_deferred(vp, m)
	return m


## Swap a label's viewport for a plain mipmapped copy once it's drawn.
func _bake(vp: SubViewport, m: StandardMaterial3D) -> void:
	await RenderingServer.frame_post_draw
	if not is_instance_valid(vp):
		return
	var img := vp.get_texture().get_image()
	if img != null and not img.is_empty():
		img.generate_mipmaps()
		m.albedo_texture = ImageTexture.create_from_image(img)
		vp.queue_free()


func _paint_vodka_label(c: Node2D, size: Vector2) -> void:
	var rect := Rect2(size.x * 0.2, 0, size.x * 0.6, size.y)
	c.draw_rect(rect, Color(0.95, 0.93, 0.87))
	var red := Color(0.75, 0.1, 0.08)
	var navy := Color(0.08, 0.14, 0.42)
	c.draw_rect(Rect2(rect.position.x, 18, rect.size.x, 16), red)
	c.draw_rect(Rect2(rect.position.x, size.y - 34, rect.size.x, 16), red)
	c.draw_string(_font, Vector2(rect.position.x, 96), "FIREWATER", HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 42, red)
	c.draw_string(_font, Vector2(rect.position.x, 236), "VODKA", HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 104, navy)
	c.draw_string(_font, Vector2(rect.position.x, 300), "40% ALC.  1000ml", HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 32, navy)
	c.draw_texture_rect(_grime_overlay(), rect, false)


func _paint_matches_label(c: Node2D, size: Vector2) -> void:
	var rect := Rect2(Vector2.ZERO, size)
	c.draw_rect(rect, Color(0.98, 0.78, 0.15))
	c.draw_rect(rect.grow(-10), Color(0.78, 0.1, 0.06), false, 14.0)
	# A flame: red outside, orange, then yellow at the heart.
	var centre := Vector2(118, 176)
	for layer in [[1.0, Color(0.78, 0.1, 0.06)], [0.66, Color(1.0, 0.45, 0.08)], [0.36, Color(1.0, 0.92, 0.4)]]:
		c.draw_colored_polygon(_flame(centre + Vector2(0, 52 * (1.0 - layer[0])), 70.0 * layer[0], 120.0 * layer[0]), layer[1])
	c.draw_string(_font, Vector2(196, 168), "MATCHES", HORIZONTAL_ALIGNMENT_CENTER, 292, 72, Color(0.1, 0.06, 0.04))
	c.draw_string(_font, Vector2(196, 222), "STRIKE ANYWHERE", HORIZONTAL_ALIGNMENT_CENTER, 292, 30, Color(0.78, 0.1, 0.06))
	c.draw_texture_rect(_grime_overlay(), rect, false)


## A back-bar bottle's label (LIQUOR_LABELS[index]), in the middle LABEL_SHARE of the texture.
func _paint_liquor_label(c: Node2D, size: Vector2, index: int) -> void:
	var spec: Array = LIQUOR_LABELS[index]
	var w := size.x * LABEL_SHARE
	var rect := Rect2((size.x - w) / 2.0, 0, w, size.y)
	c.draw_rect(rect, spec[2])
	c.draw_rect(Rect2(rect.position.x, 10, w, 12), spec[4])
	c.draw_rect(Rect2(rect.position.x, size.y - 22, w, 12), spec[4])
	var lines: PackedStringArray = String(spec[0]).split("\n")
	var font_size := 40 if lines.size() > 1 or String(spec[0]).length() > 5 else 52
	var y := 92.0 if lines.size() > 1 else 132.0
	for line in lines:
		c.draw_string(_font, Vector2(rect.position.x, y), line, HORIZONTAL_ALIGNMENT_CENTER, w, font_size, spec[3])
		y += font_size + 2
	c.draw_string(_font, Vector2(rect.position.x, size.y - 40), spec[1], HORIZONTAL_ALIGNMENT_CENTER, w, 13, spec[3])
	c.draw_texture_rect(_grime_overlay(), rect, false)


## The pint's badge: a white ring round a gold star, a banner across it. The rest stays clear glass.
func _paint_pint_badge(c: Node2D, size: Vector2) -> void:
	var centre := Vector2(size.x / 2.0, size.y * 0.42)
	var white := Color(0.97, 0.95, 0.9)
	var gold := Color(0.95, 0.72, 0.25)
	c.draw_arc(centre, 118, 0, TAU, 48, white, 14.0, true)
	c.draw_arc(centre, 98, 0, TAU, 48, gold, 6.0, true)
	var star := PackedVector2Array()
	for i in 10:
		var a := -PI / 2.0 + TAU * i / 10.0
		star.append(centre + Vector2(cos(a), sin(a)) * (66.0 if i % 2 == 0 else 27.0) + Vector2(0, -10))
	c.draw_colored_polygon(star, gold)
	var banner := Rect2(centre.x - 176, centre.y + 56, 352, 72)
	c.draw_rect(banner, white)
	c.draw_rect(banner.grow(-6), gold, false, 4.0)
	c.draw_string(_font, Vector2(banner.position.x, banner.end.y - 18), "MALORT PARTY", HORIZONTAL_ALIGNMENT_CENTER,
		banner.size.x, 46, Color(0.55, 0.08, 0.05))


## A teardrop flame standing on `base`, `width` wide and `height` tall.
static func _flame(base: Vector2, width: float, height: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 24:
		var t := TAU * i / 24.0
		var bulb := Vector2(sin(t), -cos(t))  # a circle around the flame's belly
		var y := bulb.y
		var p := Vector2(bulb.x * width / 2.0, 0)
		# The lower half stays round; the upper half narrows to a flickering tip.
		if y < 0.0:
			p.x *= 1.0 + y * 0.9
			p.y = -height * 0.32 + y * height * 0.68
			p.x += sin(y * 5.0) * width * 0.08
		else:
			p.y = -height * 0.32 + y * height * 0.32
		points.append(base + p)
	return points


# --- Meshes ---------------------------------------------------------------------------------------

## A solid of revolution: `profile` is (radius, height) points, turned about Y in `sides` steps.
## Hard edges between profile segments; around, smooth or (smooth = false) flat facets.
## UVs: u goes round `u_repeat` times, v runs down the profile.
static func lathe(profile: PackedVector2Array, sides: int, smooth: bool = true, u_repeat: float = 1.0) -> ArrayMesh:
	var total := 0.0
	for k in profile.size() - 1:
		total += profile[k].distance_to(profile[k + 1])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var run := 0.0
	for k in profile.size() - 1:
		var a: Vector2 = profile[k]
		var b: Vector2 = profile[k + 1]
		var step := a.distance_to(b)
		var d := (b - a).normalized()
		var n2 := Vector2(d.y, -d.x)  # outward, for a profile climbing the outside
		var va := 1.0 - run / total
		run += step
		var vb := 1.0 - run / total
		for i in sides:
			var t0 := TAU * i / sides
			var t1 := TAU * (i + 1) / sides
			var corners := [[a, t0, va, i], [b, t0, vb, i], [b, t1, vb, i + 1], [a, t1, va, i + 1]]
			var pos: Array = []
			for c in corners:
				pos.append(Vector3(cos(c[1]) * c[0].x, c[0].y, sin(c[1]) * c[0].x))
			var area: Vector3 = (pos[2] - pos[0]).cross(pos[3] - pos[1])
			var mid := (t0 + t1) / 2.0
			var facing := Vector3(cos(mid) * n2.x, n2.y, sin(mid) * n2.x)
			# Godot draws clockwise triangles as front faces: wind each quad to face outward.
			var order := [0, 3, 2, 0, 2, 1] if area.dot(facing) > 0.0 else [0, 1, 2, 0, 2, 3]
			for tri in 2:
				var i0: int = order[tri * 3]
				var i1: int = order[tri * 3 + 1]
				var i2: int = order[tri * 3 + 2]
				if (pos[i1] - pos[i0]).cross(pos[i2] - pos[i0]).length_squared() < 1e-14:
					continue  # the point of a fan
				for j in [i0, i1, i2]:
					var c: Array = corners[j]
					var angle: float = c[1] if smooth else mid
					st.set_normal(Vector3(cos(angle) * n2.x, n2.y, sin(angle) * n2.x))
					st.set_uv(Vector2((1.0 - float(c[3]) / sides) * u_repeat, c[2]))  # reads left to right from outside
					st.add_vertex(pos[j])
	return st.commit()


## A unit box (1 x 1 x 1, centred) with chamfered edges: scale it to size.
func _beveled_box() -> Mesh:
	if not _cache.has("beveled_box"):
		var h := 0.5
		var e := 0.12  # bevel, as a share of the unit box
		var mesh := lathe(PackedVector2Array([
			Vector2(0, -h), Vector2((h - e) * sqrt(2.0), -h), Vector2(h * sqrt(2.0), -h + e),
			Vector2(h * sqrt(2.0), h - e), Vector2((h - e) * sqrt(2.0), h), Vector2(0, h),
		]), 4, false)
		# The lathe's corners sit on the axes: turn it so its faces do.
		var turned := ArrayMesh.new()
		var arrays := mesh.surface_get_arrays(0)
		var basis := Basis(Vector3.UP, PI / 4.0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		for i in verts.size():
			verts[i] = basis * verts[i]
			normals[i] = basis * normals[i]
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		turned.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_cache["beveled_box"] = turned
	return _cache["beveled_box"]


## A unit quad lying flat, facing up.
func _quad() -> Mesh:
	if not _cache.has("quad"):
		var q := PlaneMesh.new()
		q.size = Vector2.ONE
		_cache["quad"] = q
	return _cache["quad"]


func _node(parent: Node, node_name: String) -> Node3D:
	var node := Node3D.new()
	node.name = node_name
	parent.add_child(node)
	return node


func _add(parent: Node, mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	parent.add_child(mi)
	return mi
