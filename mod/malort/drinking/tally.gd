extends RefCounted
## Session drink tracker ("the tab"). Pure logic, unit-tested in mod/tests/test_rules.gd.
##
## tally: Dictionary[String stable_key -> {"name": String, "sips": int, "finishes": int}]
## Stable keys survive online reconnects (SteamID) where network ids do not.


## Applies one minigame's results plus sips received from givers. Returns Dictionary[key -> delta sips].
## results: rules.gd result entries by player id; received: Dictionary[id -> sips given to them];
## keys / names: Dictionary[id -> stable key / display name] for every current player.
static func apply(tally: Dictionary, results: Dictionary, received: Dictionary, keys: Dictionary, names: Dictionary) -> Dictionary:
	var deltas: Dictionary = {}
	for id in keys:
		var key: String = keys[id]
		var row: Dictionary = tally.get_or_add(key, {"name": names.get(id, key), "sips": 0, "finishes": 0})
		row.name = names.get(id, row.name)
		var entry: Dictionary = results.get(id, {})
		var delta: int = int(received.get(id, 0))
		if entry.get("finish", false):
			row.finishes += 1  # finishing the drink covers this game's own sips
		else:
			delta += int(entry.get("sips", 0))
		row.sips += delta
		deltas[key] = delta
	return deltas


## Display rows, most sips first: [{"name", "sips", "delta", "finishes"}].
static func rows(tally: Dictionary, deltas: Dictionary = {}) -> Array:
	var out: Array = []
	for key in tally:
		var row: Dictionary = tally[key]
		out.append({"name": row.name, "sips": row.sips, "delta": int(deltas.get(key, 0)), "finishes": row.finishes})
	out.sort_custom(func(a, b): return a.sips > b.sips if a.sips != b.sips else a.name < b.name)
	return out
