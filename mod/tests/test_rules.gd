extends SceneTree
## Unit tests for drinking/rules.gd. Run from the repo root:
##   <godot> --headless --path mod --script res://tests/test_rules.gd

const Rules = preload("res://malort/drinking/rules.gd")
const Tally = preload("res://malort/drinking/tally.gd")
const MinigameRules = preload("res://malort/drinking/minigame_rules.gd")
const Ranking = preload("res://malort/minigames/shared/ranking.gd")
const Cups = preload("res://malort/minigames/shot_roulette/cups.gd")

var _failures: int = 0


func _init() -> void:
	_test_last_place_and_winner()
	_test_ties_for_last()
	_test_all_tied_no_last_or_winner()
	_test_blank_rounds()
	_test_events()
	_test_describe()
	_test_wipeout_replaces_other_rules()
	_test_local_device_ids()
	_test_single_player()
	_test_off_and_unknown_intensity()
	_test_session_loser()
	_test_merge()
	_test_tally()
	_test_minigame_rules()
	_test_ranking()
	_test_cups()
	print("RESULT: %s (%d failures)" % ["PASS" if _failures == 0 else "FAIL", _failures])
	quit(1 if _failures else 0)


func _check(cond: bool, what: String) -> void:
	if not cond:
		_failures += 1
		print("FAIL: ", what)


func _test_last_place_and_winner() -> void:
	var r := Rules.evaluate_minigame([1, 2, 3], [{1: 3, 2: 1, 3: 2}], {1: 3, 2: 1, 3: 2}, "normal")
	_check(r[2].sips == 2 and "last place" in r[2].reasons, "last place drinks 2 on normal")
	_check(r[1].gives == 2 and r[1].sips == 0, "winner gives 2 on normal")
	_check(r[1].give_reasons == PackedStringArray(["winner"]) and r[1].reasons.is_empty(), "give reasons kept apart from drink reasons")
	_check(not r.has(3), "middle player untouched")


func _test_ties_for_last() -> void:
	var r := Rules.evaluate_minigame([1, 2, 3], [{1: 1, 2: 1, 3: 4}], {1: 1, 2: 1, 3: 4}, "light")
	_check(r[1].sips == 1 and r[2].sips == 1, "both tied-last drink")


func _test_all_tied_no_last_or_winner() -> void:
	var r := Rules.evaluate_minigame([1, 2], [{1: 2, 2: 2}], {1: 2, 2: 2}, "heavy")
	_check(r.is_empty(), "all tied above zero: nothing")


func _test_blank_rounds() -> void:
	var rounds := [{1: 2, 2: 0}, {1: 0, 2: 1}]
	var r := Rules.evaluate_minigame([1, 2], rounds, {1: 2, 2: 1}, "normal")
	_check("blank round" in r[2].reasons and "blank round" in r[1].reasons, "blank rounds recorded")
	_check(r[2].sips == 1 + 2, "player 2: blank (1) + last (2)")
	_check(r[1].sips == 1 and r[1].gives == 2, "player 1: blank (1), gives 2")
	var light := Rules.evaluate_minigame([1, 2], rounds, {1: 2, 2: 1}, "light")
	_check(not ("blank round" in light[2].reasons), "light has no blank-round rule")
	var three_blanks := Rules.evaluate_minigame([1, 2], [{1: 1}, {1: 1}, {1: 1}], {1: 3, 2: 0}, "normal")
	_check(three_blanks[2].sips == 1 + 2, "blank counts once per minigame, not per round")


func _test_events() -> void:
	var ev := [{"id": 2, "units": 2, "reason": "shot"}, {"id": 9, "units": 1, "reason": "ghost"}]
	var r := Rules.evaluate_minigame([1, 2], [{1: 1, 2: 1}], {1: 1, 2: 1}, "heavy", ev)
	_check(r[2].sips == 4 and "shot" in r[2].reasons, "event units scale by intensity (2 x 2)")
	_check(not r.has(9), "events for unknown players ignored")
	var gives := [{"id": 1, "units": 3, "reason": "kill", "give": true}, {"id": 1, "units": 1, "reason": "shot"}]
	var g := Rules.evaluate_minigame([1, 2], [{1: 1, 2: 1}], {1: 1, 2: 1}, "heavy", gives)
	_check(g[1].gives == 6 and g[1].sips == 2, "give events add gives, scaled by intensity")


func _test_describe() -> void:
	var lines := Rules.describe("normal", PackedStringArray(["Shot: drink {n}"]))
	_check("Last place: drink 2" in lines and "Shot: drink 1" in lines, "describe fills values")
	_check(Rules.describe("off").size() == 1, "describe off")
	_check("Dead: drink 4" in Rules.describe("heavy", PackedStringArray(["Dead: drink {2n}"])), "describe fills {2n}")
	var page := Rules.briefing("normal", PackedStringArray(["Spilled: drink {n}"]))
	_check(page.begins_with("Spilled: drink 1\n\n") and "Winner gives 2, last drinks 2" in page, "briefing page: game rules, then house rules")
	_check(Rules.briefing("off") == "", "briefing page off")
	_check(not "Scored 0" in Rules.briefing("light"), "briefing page skips the blank rule when it's 0")
	for minigame in MinigameRules.TEXTS:  # the game's page fits about 30 characters a line
		for line in Rules.briefing("heavy", MinigameRules.texts(minigame)).split("\n"):
			_check(line.length() <= 38, "briefing line fits: %s" % line)
	_check(Rules.summarize_reasons(PackedStringArray(["spilled", "blank round", "spilled"])) == "spilled x2, blank round", "reasons summarized")


class FakeDirector:
	var events: Array = []

	func record_event(id: int, units: int, reason: String, give: bool) -> void:
		events.append({"id": id, "units": units, "reason": reason, "give": give})


const WHITELISTED: PackedStringArray = ["ChiselGauntlet", "ExplodingCollarRace", "EscalatorPit",
	"ManufactureGun", "SmokeBreak", "DiscoDodge", "KnifeAtTheOffice", "TrainRace", "DuckHunt",
	"GreenPea", "DvdRoomba", "JunkPlatform", "SpineBreaker", "ForkliftCertified", "BurnRecycle",
	"SteadyPour", "SlideTheGlass", "Firewater", "ShotRoulette", "Bootlegging", "MashTun"]


func _test_minigame_rules() -> void:
	for key in WHITELISTED:
		_check(not MinigameRules.texts(key).is_empty(), "rule texts for %s" % key)
	_check(MinigameRules.texts("<null>").is_empty(), "no texts for unknown minigames")
	var fake := FakeDirector.new()
	var mr := MinigameRules.new(fake)
	for method in MinigameRules._HOOKS.values():
		_check(mr.has_method(method), "hook %s exists" % method)
	for prop in ["is_attached", "ach_invalid_inputs", "dead_players"]:
		_check(mr.has_method("_changed_" + prop), "poll handler for %s" % prop)

	mr.new_round()
	_check(mr._drink_once(-1, 1, "fell") and not mr._drink_once(-1, 1, "fell"), "one-shot per round")
	mr._give_first("top", 0, 1, "first")
	mr._give_first("top", -1, 1, "first")
	mr._drink(MinigameRules.NO_ID, 1, "nobody")
	_check(fake.events.size() == 2 and fake.events[1].id == 0 and fake.events[1].give, "first award only once; no-id ignored")
	mr.new_round()
	_check(mr._drink_once(-1, 1, "fell"), "one-shot resets each round")

	fake.events.clear()
	mr._changed_dead_players(null, [], [4])
	mr._changed_dead_players(null, [4], [4, 5])
	_check(fake.events.map(func(e): return e.id) == [4, 5], "dead_players: only new entries drink")
	fake.events.clear()
	mr._penalties = {1: 7, 2: 2}
	mr.finish()
	_check(fake.events.size() == 1 and fake.events[0].id == 1 and fake.events[0].units == 2, "1 drink per 3 penalties")

	var none := MinigameRules.NO_MINIGAME
	_check(MinigameRules.is_new_minigame(1, 3, none), "first minigame of a session is new")
	_check(not MinigameRules.is_new_minigame(2, 3, 3), "round 2 keeps the minigame's state")
	_check(MinigameRules.is_new_minigame(2, 5, 3), "a different minigame is new even past round 1")
	_check(MinigameRules.is_new_minigame(1, 3, 3), "jumping back into the same minigame starts fresh")


func _test_wipeout_replaces_other_rules() -> void:
	var r := Rules.evaluate_minigame([1, 2], [{}, {}], {1: 0, 2: 0}, "heavy")
	_check(r[1].sips == 2 and r[2].sips == 2, "wipeout: everyone 2 on heavy")
	_check(r[1].reasons == PackedStringArray(["nobody scored"]), "wipeout is the only reason")


func _test_local_device_ids() -> void:
	var r := Rules.evaluate_minigame([-1, 0], [{-1: 0, 0: 3}], {-1: 0, 0: 3}, "normal")
	_check(r[-1].sips == 1 + 2 and r[0].gives == 2, "keyboard (-1) and pad 0 handled")


func _test_single_player() -> void:
	var r := Rules.evaluate_minigame([1], [{1: 2}], {1: 2}, "normal")
	_check(r.is_empty(), "solo: no last/winner")


func _test_off_and_unknown_intensity() -> void:
	_check(Rules.evaluate_minigame([1, 2], [{1: 0}], {1: 0, 2: 1}, "off").is_empty(), "off: nothing")
	_check(Rules.evaluate_session([1, 2], {1: 0, 2: 1}, "bogus").is_empty(), "unknown: nothing")


func _test_session_loser() -> void:
	var r := Rules.evaluate_session([1, 2, 3], {1: 10, 2: 4, 3: 4}, "light")
	_check(r[2].finish and r[3].finish and not r.has(1), "tied session losers finish")


func _test_tally() -> void:
	var tally: Dictionary = {}
	var keys := {-1: "dev-1", 0: "dev0"}
	var names := {-1: "ALICE", 0: "BOB"}
	var r1 := Rules.evaluate_minigame([-1, 0], [{-1: 2, 0: 0}], {-1: 2, 0: 0}, "normal")
	var d1 := Tally.apply(tally, r1, {0: 2}, keys, names)  # Alice gives her 2 to Bob
	_check(d1["dev0"] == 1 + 2 + 2 and d1["dev-1"] == 0, "own sips + received gives")
	var fin := Rules.evaluate_session([-1, 0], {-1: 5, 0: 1}, "normal")
	var d2 := Tally.apply(tally, fin, {0: 1}, keys, names)
	_check(tally["dev0"].finishes == 1 and d2["dev0"] == 1, "finish counted separately; received still added")
	var rows := Tally.rows(tally, d2)
	_check(rows[0].name == "BOB" and rows[0].sips == 6 and rows[1].sips == 0, "rows sorted by sips")
	names[-1] = "ALICE2"
	Tally.apply(tally, {}, {}, keys, names)
	_check(tally["dev-1"].name == "ALICE2", "names refresh")


func _test_merge() -> void:
	var a := Rules.evaluate_minigame([1, 2], [{1: 1, 2: 0}], {1: 1, 2: 0}, "normal")
	var m := Rules.merge(a, Rules.evaluate_session([1, 2], {1: 9, 2: 3}, "normal"))
	_check(m[2].finish and m[2].sips == 1 + 2 and m[2].reasons.size() == 3, "merge combines entries")


func _test_ranking() -> void:
	var p := Ranking.score({
		1: {"error": 0.02, "bust": false}, 2: {"error": 0.10, "bust": false},
		3: {"error": INF, "bust": true}, 4: {"error": 0.0, "bust": true},
	})
	_check(p[1] == 3 and p[2] == 2, "closer beats farther; both beat busts")
	_check(p[3] == 0 and p[4] == 0, "busts beat nobody, even with a small error")
	var tie := Ranking.score({1: {"error": 0.05, "bust": false}, 2: {"error": 0.05, "bust": false}})
	_check(tie[1] == 0 and tie[2] == 0, "ties score the same")


func _test_cups() -> void:
	var swaps := [[0, 1], [1, 2], [0, 2]]
	_check(Cups.slots_after(3, swaps, 0) == [0, 1, 2], "no swaps: cups stay put")
	_check(Cups.slots_after(3, swaps, 1) == [1, 0, 2], "first swap trades slots 0 and 1")
	_check(Cups.track(0, 3, swaps) == 0 and Cups.track(1, 3, swaps) == 2 and Cups.track(2, 3, swaps) == 1, "track follows a cup")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for cups in [3, 5, 9]:
		var s := Cups.make_swaps(rng, cups, 40)
		_check(s.size() == 40, "make_swaps count (%d cups)" % cups)
		var ok := true
		for i in s.size():
			var gap: int = s[i][1] - s[i][0]
			ok = ok and gap >= 1 and gap <= 2 and s[i][0] >= 0 and s[i][1] < cups and (i == 0 or s[i] != s[i - 1])
		_check(ok, "swaps are in reach, in range and never repeat (%d cups)" % cups)
		var order := Cups.slots_after(cups, s, s.size())
		var sorted := order.duplicate()
		sorted.sort()
		_check(sorted == range(cups), "every slot holds one cup (%d cups)" % cups)
	var p := Cups.points({-1: 0, 0: 2, 1: Cups.NO_PICK, 2: 2}, 2)
	_check(p[-1] == 0 and p[0] == 1 and p[1] == 0 and p[2] == 1, "the water scores 1 (shared too); a Malort or no pick scores 0")
