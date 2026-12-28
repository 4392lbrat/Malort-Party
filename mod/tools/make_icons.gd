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
