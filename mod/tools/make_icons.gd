extends SceneTree
## Draws the picker icons for Malort minigames (256x256 light-grey glyphs on transparent, like
## the game's own). Run from the repo root:
##   <godot> --headless --path mod --script res://tools/make_icons.gd

const INK := Color(0.86, 0.86, 0.86)
const SIZE := 256


func _init() -> void:
	_steady_pour().save_png("res://malort/minigames/steady_pour/icon.png")
	_slide_the_glass().save_png("res://malort/minigames/slide_the_glass/icon.png")
	_firewater().save_png("res://malort/minigames/firewater/icon.png")
	_shot_roulette().save_png("res://malort/minigames/shot_roulette/icon.png")
	_bootlegging().save_png("res://malort/minigames/bootlegging/icon.png")
	_mash_tun().save_png("res://malort/minigames/mash_tun/icon.png")
	print("icons written")
	quit()


func _new() -> Image:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	return img


## Outline of a glass, wider at the top, with liquid up to fill (0..1).
func _glass(img: Image, cx: int, top: int, bottom: int, half_top: int, half_bottom: int, fill: float, wall: int) -> void:
	for y in range(top, bottom + 1):
		var t := float(y - top) / float(bottom - top)
		var half := int(lerpf(half_top, half_bottom, t))
		var liquid_from := bottom - int((bottom - top) * fill)
		for x in range(cx - half, cx + half + 1):
			var on_wall := x < cx - half + wall or x > cx + half - wall or y > bottom - wall
			if on_wall or y >= liquid_from:
				img.set_pixel(x, y, INK)


func _steady_pour() -> Image:
	var img := _new()
	img.fill_rect(Rect2i(40, 28, 120, 26), INK)  # tap arm
	img.fill_rect(Rect2i(134, 28, 26, 58), INK)  # spout
	img.fill_rect(Rect2i(56, 8, 18, 30), INK)  # handle
	img.fill_rect(Rect2i(142, 96, 10, 30), INK)  # stream
	_glass(img, 147, 112, 236, 54, 42, 0.62, 9)
	# A head of foam on the beer: a band with a lumpy top, a thin gap below it.
	img.fill_rect(Rect2i(105, 134, 85, 19), INK)
	for cx in [114, 132, 150, 168, 184]:
		for y in range(118, 140):
			for x in range(cx - 13, cx + 14):
				if Vector2(x - cx, y - 134).length() <= 12.5 and x > 101 and x < 194:
					img.set_pixel(x, y, INK)
	return img


func _slide_the_glass() -> Image:
	var img := _new()
	_glass(img, 150, 70, 176, 40, 32, 0.6, 9)
	for i in 3:  # speed lines
		img.fill_rect(Rect2i(20 + i * 12, 92 + i * 28, 70 - i * 12, 10), INK)
	img.fill_rect(Rect2i(8, 188, 210, 12), INK)  # the bar top
	img.fill_rect(Rect2i(222, 150, 12, 96), INK)  # the edge
	return img


## A bottle with a flame rising from its neck.
func _firewater() -> Image:
	var img := _new()
	img.fill_rect(Rect2i(90, 124, 76, 120), INK)  # body
	img.fill_rect(Rect2i(112, 92, 32, 36), INK)  # shoulder
	img.fill_rect(Rect2i(119, 70, 18, 26), INK)  # neck
	img.fill_rect(Rect2i(102, 156, 52, 44), Color(0, 0, 0, 0))  # label (cut out)
	# Flame: a teardrop above the neck, leaning right, with a hollow core.
	for y in range(2, 68):
		var t := float(y - 2) / 65.0  # 0 at the tip, 1 at the base
		var half := int(34.0 * sin(t * PI * 0.62)) + 2
		var cx := 128 + int(22.0 * (1.0 - t) * (1.0 - t))
		for x in range(cx - half, cx + half + 1):
			var inner := absi(x - cx) < half - 11 and t > 0.45 and t < 0.92
			if not inner:
				img.set_pixel(x, y, INK)
	return img


## Three shot glasses, the middle one full, with a swap arrow arcing over the outer two.
func _shot_roulette() -> Image:
	var img := _new()
	for i in 3:
		_glass(img, 48 + i * 80, 150, 226, 32, 24, 0.72 if i == 1 else 0.0, 9)
	img.fill_rect(Rect2i(10, 234, 236, 12), INK)  # the bar top
	# The arc: half an ellipse from the left glass to the right one, arrowheads at both ends.
	for a in range(0, 181):
		var t := deg_to_rad(float(a))
		var p := Vector2(128 - 80 * cos(t), 128 - 84 * sin(t))
		img.fill_rect(Rect2i(int(p.x) - 5, int(p.y) - 5, 11, 11), INK)
	for end in [48, 208]:
		for row in 22:
			img.fill_rect(Rect2i(end - 22 + row, 112 + row, 45 - row * 2, 1), INK)
	return img


## A square whiskey bottle in a searchlight: the lamp top right, its beam a solid wedge, the bottle
## standing in it with a dark outline.
func _bootlegging() -> Image:
	var img := _new()
	var lamp := Vector2(222, 34)
	var a := (Vector2(-10, 150) - lamp).angle()  # the beam's two edges
	var b := (Vector2(120, 270) - lamp).angle()
	for y in SIZE:
		for x in SIZE:
			var to := Vector2(x, y) - lamp
			var ang := to.angle()
			if to.length() > 34 and ang >= minf(a, b) and ang <= maxf(a, b):
				img.set_pixel(x, y, INK)
	for y in range(-28, 29):  # the lamp: a disc
		for x in range(-28, 29):
			if Vector2(x, y).length() <= 28:
				img.set_pixel(int(lamp.x) + x, int(lamp.y) + y, INK)
	var shape := [Rect2i(40, 132, 80, 108), Rect2i(60, 104, 40, 30), Rect2i(69, 70, 22, 36), Rect2i(65, 62, 30, 10)]
	var clear := Color(0, 0, 0, 0)
	for r in shape:  # a gap round the bottle so it stands out of the light
		img.fill_rect(r.grow(8), clear)
	for r in shape:
		img.fill_rect(r, INK)
	img.fill_rect(Rect2i(52, 164, 56, 40), clear)  # label (cut out)
	return img


## A cask floating in the mash: a barrel (hoops cut out) riding on waves, bubbles above.
func _mash_tun() -> Image:
	var img := _new()
	var clear := Color(0, 0, 0, 0)
	for x in SIZE:  # the mash: a wavy surface, solid below
		var top := 176.0 + 9.0 * sin(x / 18.0)
		for y in range(int(top), SIZE - 8):
			img.set_pixel(x, y, INK)
	var cask := Rect2i(70, 74, 116, 118)
	for y in range(cask.position.y - 10, cask.end.y + 10):  # a gap round the cask so it stands out
		for x in range(cask.position.x - 10, cask.end.x + 10):
			if _in_cask(x, y, cask, 10):
				img.set_pixel(x, y, clear)
	for y in range(cask.position.y, cask.end.y):
		for x in range(cask.position.x, cask.end.x):
			if _in_cask(x, y, cask, 0):
				img.set_pixel(x, y, INK)
	for hy in [cask.position.y + 22, cask.end.y - 26]:  # hoops (cut out)
		img.fill_rect(Rect2i(cask.position.x - 6, hy, cask.size.x + 12, 8), clear)
	for b in [Vector3(56, 60, 12), Vector3(196, 44, 9), Vector3(214, 92, 6), Vector3(34, 118, 7)]:  # bubbles
		for y in range(-int(b.z), int(b.z) + 1):
			for x in range(-int(b.z), int(b.z) + 1):
				var d := Vector2(x, y).length()
				if d <= b.z and d >= b.z - 3.5:
					img.set_pixel(int(b.x) + x, int(b.y) + y, INK)
	return img


## Inside a barrel shape that bulges at the middle (grown by `grow`).
func _in_cask(x: int, y: int, r: Rect2i, grow: int) -> bool:
	var k := (y - r.position.y) / float(r.size.y)  # 0 top .. 1 bottom
	var half := r.size.x / 2.0 * (0.84 + 0.16 * sin(PI * clampf(k, 0.0, 1.0))) + grow
	return absf(x - (r.position.x + r.size.x / 2.0)) <= half
