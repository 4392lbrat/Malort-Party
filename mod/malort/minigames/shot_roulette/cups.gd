extends RefCounted
## Pure Shot Roulette logic (unit-tested in mod/tests/test_rules.gd): the shuffle, where the water
## ends up, and the round's points. Cups are numbered by the slot they start in.

const NO_PICK := -1  # a player who never picked a cup


## `count` swaps of two slots one or two apart (a hand's reach), never the same pair twice running.
static func make_swaps(rng: RandomNumberGenerator, cups: int, count: int) -> Array:
	var swaps := []
	var last := []
	while swaps.size() < count:
		var gap := 2 if cups >= 3 and rng.randf() < 0.35 else 1
		var a := rng.randi_range(0, cups - 1 - gap)
		var pair := [a, a + gap]
		if pair != last:
			swaps.append(pair)
			last = pair
	return swaps


## The slot each cup is in after the first `done` swaps: cup -> slot.
static func slots_after(cups: int, swaps: Array, done: int) -> Array:
	var slot_of := range(cups)
	var cup_at := range(cups)
	for i in mini(done, swaps.size()):
		var a: int = swaps[i][0]
		var b: int = swaps[i][1]
		var ca: int = cup_at[a]
		var cb: int = cup_at[b]
		cup_at[a] = cb
		cup_at[b] = ca
		slot_of[ca] = b
		slot_of[cb] = a
	return slot_of


## The slot the cup starting in `start` ends up in.
static func track(start: int, cups: int, swaps: Array) -> int:
	return slots_after(cups, swaps, swaps.size())[start]


## 1 for every player who found the water, 0 for everyone else (a Malort, or no pick at all).
static func points(picks: Dictionary, safe_slot: int) -> Dictionary:
	var p := {}
	for id in picks:
		p[id] = 1 if picks[id] == safe_slot and safe_slot != NO_PICK else 0
	return p
