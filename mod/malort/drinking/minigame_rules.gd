extends RefCounted
## Minigame-specific drinking rules: the texts for the rules screen, plus host-side hooks that
## turn in-game events into director.record_event() calls. See docs/minigames.md for the table.
##
## The director creates one instance per minigame (all rounds) on the host, forwards every node
## added to the tree while it is active, calls poll() each frame and round_finished() after each
## round, then finish() at MinigameEnd. Nodes are matched by their script's class_name (strings,
## so nothing breaks at parse time if the game renames a class); every signal handler reads the
## player id at emit time because player_presence is assigned after the node enters the tree.
##
## No references to game autoloads here, so the unit tests can load this file.

## Rule texts by MinigameIdentifier name. "{n}" = one event's sips, "{2n}" = two events' sips.
const TEXTS: Dictionary = {
	"SmokeBreak": ["Shot by the trolley: drink {n}", "Every coughing fit: drink {n}"],
	"ManufactureGun": ["Shot dead: drink {n}", "Every kill: give {n}"],
	"EscalatorPit": ["Shredded: drink {n}", "First to the top: give {n}"],
	"ChiselGauntlet": ["Failed inspection: drink {n}"],
	"ExplodingCollarRace": ["Blown up: drink {n}", "First to finish: give {n}"],
	"TrainRace": ["Hit by the train: drink {n}"],
	"DiscoDodge": ["Fell: drink {n}", "First to fall each round: drink {n} more"],
	"GreenPea": ["Caught eating: drink {n}", "Plate not finished at the end: drink {n}"],
	"KnifeAtTheOffice": ["Infected: drink {n}", "Every infection you cause: give {n}"],
	"DuckHunt": ["Duck hit but alive: drink {n}", "Duck shot dead: drink {2n}",
		"Hunter, every kill: give {n}", "Duck that escapes: give {n}"],
	"DvdRoomba": ["Sliced: drink {n}", "Shoved someone into a disc: give {n}"],
	"JunkPlatform": ["Fell or crushed: drink {n}", "Knocked someone off: give {n}"],
	"SpineBreaker": ["Grabbed by the Spine Breaker: drink {n}", "Spine broken: drink {n}"],
	"BurnRecycle": ["Eliminated: drink {n}", "Every 3 wrong sorts: drink {n}"],
	"ForkliftCertified": ["Eliminated: drink {n}"],
	# Malort minigames report their own events through the malort_event signal.
	"SteadyPour": ["Over the line or spilled: drink {n}", "Perfect pour: give {n}"],
	"SlideTheGlass": ["Shortest slide, shot: drink {2n}", "Last one standing: give {2n}", "Perfect slide: give {n}"],
	"Firewater": ["Burned: drink {n}", "Set yourself on fire: drink {2n}", "Every kill: give {n}", "Last one standing: give {n}"],
	"ShotRoulette": ["Downed the Malort: drink {2n}", "First to lock in the water: give {n}"],
	"Bootlegging": ["Shot by the fed: drink {2n}", "Caught at dawn: drink {n}", "First to the truck: give {n}",
		"Shoved someone into the light: give {n}", "Bounced someone into the light: give {n}"],
	"MashTun": ["Out of lives: drink {2n}", "Knocked someone out: give {n}", "Last one standing: give {n}"],
}

const PENALTIES_PER_DRINK: int = 3
const NO_ID: int = -1000000  # local ids include -1 (keyboard) and 0 (pad 0), so never use those
const NO_MINIGAME: int = -1  # MinigameIdentifier values start at 0

var _director: Object  # anything with record_event(id, units, reason, give)
var _done: Dictionary = {}  # "reason|id" -> true: one-shot events, reset each round
var _firsts: Dictionary = {}  # "first" awards already handed out this round
var _round_nodes: Dictionary = {}  # class_name -> Array[Node] seen this round
var _polls: Array = []  # [node, property, last_value] watched every frame
var _penalties: Dictionary = {}  # id -> wrong sorts across all rounds (The Filter)


static func texts(minigame_key: String) -> PackedStringArray:
	return PackedStringArray(TEXTS.get(minigame_key, []))


## True when a round belongs to a different minigame than the state held for `held_id`.
## Round 1 is always new: the controller resets it on every load, including a jump back
## into the same minigame.
static func is_new_minigame(round_number: int, minigame_id: int, held_id: int) -> bool:
	return round_number <= 1 or minigame_id != held_id


func _init(director: Object) -> void:
	_director = director


func new_round() -> void:
	_done.clear()
	_firsts.clear()
	_round_nodes.clear()
	_polls.clear()


func on_node_added(node: Node) -> void:
	var script: Script = node.get_script()
	if script == null:
		return
	if node.has_signal("malort_event"):  # our own minigames
		node.malort_event.connect(func(id, units, reason, give) -> void:
			if give:
				_give(id, units, reason)
			else:
				_drink(id, units, reason))
		return
	var cls := String(script.get_global_name())
	if cls == "" or not _HOOKS.has(cls):
		return
	_round_nodes.get_or_add(cls, []).append(node)
	call(_HOOKS[cls], node)


func poll() -> void:
	for watch in _polls:
		var node = watch[0]  # untyped: it may have been freed
		if not is_instance_valid(node):
			continue
		var value = node.get(watch[1])
		if value == null:
			continue
		if value is Array:  # only ever grows; size avoids typed-vs-untyped Array equality
			if value.size() == watch[2].size():
				continue
		elif value == watch[2]:
			continue
		var before = watch[2]
		watch[2] = value.duplicate() if value is Array else value
		call("_changed_" + watch[1], node, before, value)


func round_finished() -> void:
	poll()
	for node in _round_nodes.get("GreenPeaPlayer", []):
		if is_instance_valid(node) and not node.get("is_dead") and not node.get("is_finished"):
			_drink(_pid(node), 1, "plate not finished")


## Flushes rules that span the whole minigame. Call once at MinigameEnd.
func finish() -> void:
	for id in _penalties:
		var units: int = _penalties[id] / PENALTIES_PER_DRINK
		if units > 0:
			_drink(id, units, "%d wrong sorts" % _penalties[id])
	_penalties.clear()


# --- Hooks by class_name -----------------------------------------------------------------

const _HOOKS: Dictionary = {
	"SmokeBreakPlayer": "_hook_smoke_break",
	"SmokeBreakPlayer_Anim": "_hook_smoke_break_anim",
	"ManufactureGunPlayer": "_hook_manufacture_gun",
	"EscalatorPitPlayer": "_hook_escalator_pit",
	"ChiselGauntletShotgunHandler": "_hook_chisel_gauntlet",
	"ExplodingCollarRacePlayer": "_hook_exploding_collar_race",
	"TrainRacePlayer": "_hook_train_race",
	"DiscoDodgePlayer": "_hook_disco_dodge",
	"GreenPeaPlayer": "_hook_green_pea",
	"KnifeAtTheOfficePlayer": "_hook_knife_at_the_office",
	"DuckHuntDuckPlayer": "_hook_duck_hunt_duck",
	"DuckHuntHunterPlayer": "_hook_noop",  # tracked in _round_nodes for kill credit
	"DvdRoombaPlayer": "_hook_dvd_roomba",
	"JunkPlatformPlayer": "_hook_junk_platform",
	"SpineBreakerPlayer": "_hook_spine_breaker",
	"SpineBreakerDevice": "_hook_spine_breaker_device",
	"BurnRecyclePlayer": "_hook_burn_recycle_player",
	"BurnRecycleMinigame": "_hook_dead_players_list",
	"ForkliftCertifiedMinigame": "_hook_dead_players_list",
}


func _hook_noop(_node: Node) -> void:
	pass


## eliminate_rpc (call_local) emits eliminated() on every peer.
func _hook_smoke_break(node: Node) -> void:
	node.eliminated.connect(func() -> void: _drink_once(_pid(node), 1, "shot by the trolley"))


## Coughing only shows up as start_coughing.rpc() (call_local) playing a "coughingN" animation.
func _hook_smoke_break_anim(node: Node) -> void:
	node.ready.connect(func() -> void:
		var anim: AnimationPlayer = node.get("anim_player")
		if anim:
			anim.animation_started.connect(func(anim_name) -> void:
				if String(anim_name).begins_with("coughing"):
					_drink(_pid(node.get("player")), 1, "coughing fit")),
		CONNECT_ONE_SHOT)


## dead(id, killer) fires on every peer after kill_rpc.
func _hook_manufacture_gun(node: Node) -> void:
	node.dead.connect(func(id, killer) -> void:
		if _drink_once(id, 1, "shot dead") and killer != id:
			_give(killer, 1, "kill"))


## kill_rpc emits dead() with the local peer's id, so read the node's own id instead.
func _hook_escalator_pit(node: Node) -> void:
	node.dead.connect(func(_wrong_id) -> void: _drink_once(_pid(node), 1, "shredded"))
	node.top_reached.connect(func() -> void: _give_first("top", _pid(node), 1, "first to the top"))


## eliminate_player_by_id fires on every peer from verifiy_player_rpc.
func _hook_chisel_gauntlet(node: Node) -> void:
	node.eliminate_player_by_id.connect(func(id) -> void: _drink_once(id, 1, "failed inspection"))


## exploded(id) is server-only but has two emit paths; finish_reached() comes from finished_rpc.
func _hook_exploding_collar_race(node: Node) -> void:
	node.exploded.connect(func(id) -> void: _drink_once(id, 1, "blown up"))
	node.finish_reached.connect(func() -> void: _give_first("finish", _pid(node), 1, "first to finish"))


func _hook_train_race(node: Node) -> void:
	node.event_died.connect(func(id) -> void: _drink_once(id, 1, "hit by the train"))


func _hook_disco_dodge(node: Node) -> void:
	node.died.connect(func(id) -> void:
		if _drink_once(id, 1, "fell") and not _firsts.has("fall"):
			_firsts["fall"] = true
			_drink(id, 1, "first to fall"))


## died(id) is server-only (shot by the Host). "Not finished" is checked in round_finished().
func _hook_green_pea(node: Node) -> void:
	node.died.connect(func(id) -> void: _drink_once(id, 1, "caught eating"))


func _hook_knife_at_the_office(node: Node) -> void:
	node.infected.connect(func(id, by) -> void:
		if _drink_once(id, 1, "infected") and by != id:
			_give(by, 1, "infection"))


## shot_rpc (call_local): shot_not_dead() while health remains, else got_shot(id) once.
func _hook_duck_hunt_duck(node: Node) -> void:
	node.shot_not_dead.connect(func() -> void: _drink(_pid(node), 1, "hit by the hunter"))
	node.got_shot.connect(func(id) -> void:
		if _drink_once(id, 2, "shot dead"):
			for hunter in _round_nodes.get("DuckHuntHunterPlayer", []):
				if is_instance_valid(hunter):
					_give(_pid(hunter), 1, "kill"))
	node.finished.connect(func(id) -> void: _give_once(id, 1, "escaped"))


## The game only reports a shover when its id != 0, which drops local pad 0, so read the
## node's own shove state instead (shoved and its shover id are cleared together).
func _hook_dvd_roomba(node: Node) -> void:
	node.event_died.connect(func(id) -> void:
		if _drink_once(id, 1, "sliced") and node.get("shoved"):
			var shover: int = node.get("ach_shoved_by_network_id")
			if shover != id:
				_give(shover, 1, "shoved someone in"))


## emit_died is server-only and also used by the compactor. event_fallen(by) uses 0 for
## "nobody", so trust a 0 only while the faller is still knocked down (is_hit).
func _hook_junk_platform(node: Node) -> void:
	node.emit_died.connect(func(id) -> void: _drink_once(id, 1, "fell or crushed"))
	node.event_fallen.connect(func(by) -> void:
		var faller := _pid(node)
		if (by != 0 or node.get("is_hit")) and by != faller and not _done.has("knocked|%d" % faller):
			_done["knocked|%d" % faller] = true
			_give(by, 1, "knocked someone off"))


func _hook_spine_breaker(node: Node) -> void:
	node.emit_died.connect(func(id) -> void: _drink_once(id, 1, "spine broken"))


## Grabs have no signal: watch is_attached (set by set_is_attached_rpc, call_local).
func _hook_spine_breaker_device(node: Node) -> void:
	_polls.append([node, "is_attached", false])


func _changed_is_attached(node: Node, _before, now) -> void:
	if now:
		var victim = node.get("attached_to")
		if victim == null:
			victim = node.get("target")
		_drink(_pid(victim), 1, "grabbed")


## Wrong sorts have no signal, but burn_rpc/recycle_rpc (call_local) count them on every peer.
func _hook_burn_recycle_player(node: Node) -> void:
	_polls.append([node, "ach_invalid_inputs", 0])


func _changed_ach_invalid_inputs(node: Node, before, now) -> void:
	if int(now) > int(before):  # it resets to 0 when the player is eliminated
		var id := _pid(node)
		if id != NO_ID:
			_penalties[id] = int(_penalties.get(id, 0)) + int(now) - int(before)


## The Filter and Forklift Certified eliminate players without a signal; the host's main
## script appends them to dead_players.
func _hook_dead_players_list(node: Node) -> void:
	_polls.append([node, "dead_players", []])


func _changed_dead_players(_node: Node, before, now) -> void:
	for id in now:
		if not before.has(id):
			_drink_once(id, 1, "eliminated")


# --- Recording -------------------------------------------------------------------------------

static func _pid(node) -> int:
	if node == null or not is_instance_valid(node):
		return NO_ID
	var presence = node.get("player_presence")
	return presence.network_id if presence else NO_ID


func _drink(id: int, units: int, reason: String) -> void:
	if id != NO_ID:
		_director.record_event(id, units, reason, false)


func _give(id: int, units: int, reason: String) -> void:
	if id != NO_ID:
		_director.record_event(id, units, reason, true)


## Returns true the first time this (reason, player) happens this round.
func _drink_once(id: int, units: int, reason: String) -> bool:
	var key := "%s|%d" % [reason, id]
	if id == NO_ID or _done.has(key):
		return false
	_done[key] = true
	_drink(id, units, reason)
	return true


func _give_once(id: int, units: int, reason: String) -> void:
	var key := "%s|%d" % [reason, id]
	if id != NO_ID and not _done.has(key):
		_done[key] = true
		_give(id, units, reason)


func _give_first(what: String, id: int, units: int, reason: String) -> void:
	if id != NO_ID and not _firsts.has(what):
		_firsts[what] = true
		_give(id, units, reason)
