extends RefCounted
## Pure round scoring for Malort minigames (unit-tested in mod/tests/test_rules.gd).
## A result is a Dictionary with "error" (lower is better) and "bust" (true = failed attempt).


## Points = how many other players you beat. Any non-bust beats a bust; busts beat nobody.
static func score(results: Dictionary) -> Dictionary:
	var points := {}
	for a in results:
		points[a] = 0
		for b in results:
			if a != b and beats(results[a], results[b]):
				points[a] += 1
	return points


static func beats(a: Dictionary, b: Dictionary) -> bool:
	if a.bust != b.bust:
		return not a.bust
	return not a.bust and a.error < b.error
