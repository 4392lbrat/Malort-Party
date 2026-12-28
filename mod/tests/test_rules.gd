extends SceneTree
## Unit tests for drinking/rules.gd. Run from the repo root:
##   <godot> --headless --path mod --script res://tests/test_rules.gd

const Rules = preload("res://malort/drinking/rules.gd")

var _failures: int = 0


func _init() -> void:
	_test_last_place_and_winner()
	_test_ties_for_last()
	_test_all_tied_no_last_or_winner()
	_test_blank_rounds()
	_test_wipeout_replaces_other_rules()
	_test_local_device_ids()
	_test_single_player()
	_test_off_and_unknown_intensity()
	_test_session_loser()
	_test_merge()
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
	_check("blank round 1" in r[2].reasons and "blank round 2" in r[1].reasons, "blank rounds recorded")
	_check(r[2].sips == 1 + 2, "player 2: blank (1) + last (2)")
	_check(r[1].sips == 1 and r[1].gives == 2, "player 1: blank (1), gives 2")
	var light := Rules.evaluate_minigame([1, 2], rounds, {1: 2, 2: 1}, "light")
	_check(not ("blank round 1" in light[2].reasons), "light has no blank-round rule")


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


func _test_merge() -> void:
	var a := Rules.evaluate_minigame([1, 2], [{1: 1, 2: 0}], {1: 1, 2: 0}, "normal")
	var m := Rules.merge(a, Rules.evaluate_session([1, 2], {1: 9, 2: 3}, "normal"))
	_check(m[2].finish and m[2].sips == 1 + 2 and m[2].reasons.size() == 3, "merge combines entries")
