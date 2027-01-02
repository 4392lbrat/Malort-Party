extends RefCounted
## Pure drinking-rule logic: no game or scene dependencies, so it can be unit-tested
## with the plain Godot editor binary (see mod/tests/test_rules.gd).
##
## Results are Dictionary[int player_id -> Dictionary] where each entry is
## { "sips": int, "gives": int, "finish": bool, "reasons": PackedStringArray, "give_reasons": PackedStringArray }
## (reasons: why they drink; give_reasons: why they give).
## Player ids are network ids online, device ids locally (-1 = keyboard), so any int is valid.

const INTENSITIES: PackedStringArray = ["off", "light", "normal", "heavy"]

const SIPS: Dictionary = {
	"light": {"blank": 0, "last": 1, "give": 1, "wipeout": 1, "event": 1},
	"normal": {"blank": 1, "last": 2, "give": 2, "wipeout": 1, "event": 1},
	"heavy": {"blank": 2, "last": 3, "give": 3, "wipeout": 2, "event": 2},
}


static func empty_entry() -> Dictionary:
	return {"sips": 0, "gives": 0, "finish": false, "reasons": PackedStringArray(), "give_reasons": PackedStringArray()}


## round_scores: one Dictionary[id -> points] per round, in order. Missing ids count as 0.
## game_scores: Dictionary[id -> points] for the whole minigame.
## events: minigame-specific rules, Array of {"id": int, "units": int, "reason": String, "give": bool};
##   each unit is worth SIPS[intensity].event sips, drunk by id (or given out by id if "give").
static func evaluate_minigame(player_ids: Array, round_scores: Array, game_scores: Dictionary, intensity: String, events: Array = []) -> Dictionary:
	var result: Dictionary = {}
	if not SIPS.has(intensity) or player_ids.is_empty():
		return result
	var sips: Dictionary = SIPS[intensity]

	for ev in events:
		if ev.id in player_ids:
			var amount: int = int(ev.units) * sips.event
			if ev.get("give", false):
				_add(result, ev.id, 0, amount, ev.reason)
			else:
				_add(result, ev.id, amount, 0, ev.reason)

	var everyone_blank := true
	for id in player_ids:
		if int(game_scores.get(id, 0)) > 0:
			everyone_blank = false
			break

	if everyone_blank:
		for id in player_ids:
			_add(result, id, sips.wipeout, 0, "nobody scored")
		return result

	# Once per minigame, not per round, to keep long multi-round sessions sane.
	if sips.blank > 0:
		for id in player_ids:
			for scores in round_scores:
				if int(scores.get(id, 0)) <= 0:
					_add(result, id, sips.blank, 0, "blank round")
					break

	if player_ids.size() >= 2:
		var low: int = _min_score(player_ids, game_scores)
		var high: int = _max_score(player_ids, game_scores)
		if low != high:
			for id in player_ids:
				var score := int(game_scores.get(id, 0))
				if score == low:
					_add(result, id, sips.last, 0, "last place")
				if score == high:
					_add(result, id, 0, sips.give, "winner")
	return result


static func evaluate_session(player_ids: Array, total_scores: Dictionary, intensity: String) -> Dictionary:
	var result: Dictionary = {}
	if not SIPS.has(intensity) or player_ids.size() < 2:
		return result
	var low: int = _min_score(player_ids, total_scores)
	if low == _max_score(player_ids, total_scores):
		return result
	for id in player_ids:
		if int(total_scores.get(id, 0)) == low:
			var entry: Dictionary = result.get_or_add(id, empty_entry())
			entry.finish = true
			entry.reasons.append("session loser")
	return result


## Merges b into a (both evaluate_* results) and returns a.
static func merge(a: Dictionary, b: Dictionary) -> Dictionary:
	for id in b:
		var src: Dictionary = b[id]
		var dst: Dictionary = a.get_or_add(id, empty_entry())
		dst.sips += src.sips
		dst.gives += src.gives
		dst.finish = dst.finish or src.finish
		dst.reasons.append_array(src.reasons)
		dst.give_reasons.append_array(src.give_reasons)
	return a


## Human-readable rule list for the F7 reference. specific: minigame-specific rule texts,
## where "{n}" is one event's sips and "{2n}" two events' sips.
static func describe(intensity: String, specific: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	if not SIPS.has(intensity):
		return PackedStringArray(["Drinking is OFF."])
	var s: Dictionary = SIPS[intensity]
	var out := PackedStringArray()
	if s.blank > 0:
		out.append("Scored nothing in a round: drink %d (once per game)" % s.blank)
	out.append("Last place: drink %d" % s.last)
	out.append("Winner: give out %d" % s.give)
	out.append("Nobody scored: everyone drinks %d (replaces the above)" % s.wipeout)
	out.append("Lowest total at session end: finish your drink")
	out.append_array(_fill(specific, s))
	return out


## The DRINKING page of the briefing screen: this game's rules first, then the house rules, in lines
## short enough for the game's page (about 30 characters). "" when drinking is off.
static func briefing(intensity: String, specific: PackedStringArray = PackedStringArray()) -> String:
	if not SIPS.has(intensity):
		return ""
	var s: Dictionary = SIPS[intensity]
	var out := _fill(specific, s)
	if not out.is_empty():
		out.append("")
	out.append("Winner gives %d, last drinks %d" % [s.give, s.last])
	if s.blank > 0:
		out.append("Scored 0 in a round: drink %d" % s.blank)
	out.append("Nobody scores: all drink %d" % s.wipeout)
	out.append("Lowest at the end: finish it")
	return "\n".join(out)


static func _fill(specific: PackedStringArray, s: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for text in specific:
		out.append(text.replace("{2n}", str(2 * s.event)).replace("{n}", str(s.event)))
	return out


static func _add(result: Dictionary, id: int, sips: int, gives: int, reason: String) -> void:
	var entry: Dictionary = result.get_or_add(id, empty_entry())
	entry.sips += sips
	entry.gives += gives
	if gives > 0:
		entry.give_reasons.append(reason)
	else:
		entry.reasons.append(reason)


static func _min_score(ids: Array, scores: Dictionary) -> int:
	var v: int = int(scores.get(ids[0], 0))
	for id in ids:
		v = mini(v, int(scores.get(id, 0)))
	return v


static func _max_score(ids: Array, scores: Dictionary) -> int:
	var v: int = int(scores.get(ids[0], 0))
	for id in ids:
		v = maxi(v, int(scores.get(id, 0)))
	return v


## "spilled, spilled, last place" -> "spilled x2, last place" (first-seen order).
static func summarize_reasons(reasons: PackedStringArray) -> String:
	var counts: Dictionary = {}
	for r in reasons:
		counts[r] = int(counts.get(r, 0)) + 1
	var parts := PackedStringArray()
	for r in counts:
		parts.append(r if counts[r] == 1 else "%s x%d" % [r, counts[r]])
	return ", ".join(parts)
