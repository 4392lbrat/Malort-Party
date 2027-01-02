extends "res://malort/minigames/shared/arena_minigame.gd"
## FIREWATER: a bar-room brawl with vodka and matches. Last one standing. The rules:
##   - Bottles of vodka and boxes of matches drop from the sky (a shadow shows where). One that lands
##     on a player stuns them for a moment. Run over one to carry it; tap to throw ~5 m.
##   - Empty-handed, the same button pushes whoever is just in front: they're shoved back about
##     1.5 m and drop what they carry. If fire gets them within PUSH_CREDIT_MS, the kill is the pusher's.
##   - A bottle leaves a puddle where it lands; a player it hits is soaked (and splashes the floor).
##     Walking through a puddle soaks you too. Wet wears off after WET_S.
##   - A match lights the puddle it lands in (fire spreads to touching puddles) and sets fire to the
##     player it hits.
##   - Fire: wet players catch fire at once. Dry players are singed the first time (slowed, with a
##     moment to get out) and catch fire the second. Burning players run a little faster, set fire to
##     anyone they touch and any puddle they cross, and die after BURN_S.
##   - Kills go to whoever's match started the fire (+1). Dying in your own fire: drink double.
##   - After play_seconds: sudden death. Puddles appear and catch fire until one player is left (or
##     SUDDEN_DEATH_S more pass and the survivors share it).
##
## Everything is decided by the host and shown on every peer through RPCs:
##   Items: the host lays out the first ones in the round params and tops them up (_spawn_item_rpc).
##   Every peer animates the fall itself; on the host, the landing decides who is stunned
##   (_stun_rpc) and bounces the item off them (_bounce_rpc). Sudden-death bottles fall the same
##   way (_sky_bottle_rpc) and smash into puddles.
##   Walking over an item picks it up if your hands are empty (_pickup_rpc). The controlling peer
##   taps to ask the host to throw or, empty-handed, to push (_push_request_rpc -> _push_rpc: each
##   victim's own peer applies the knockback, since it moves that player; _knock_loose_rpc).
##   Throws: the controlling peer asks the host (_throw_request_rpc, with where it is and which way it faces);
##   the host flies the item along a fixed arc, checks walls and players each frame, and announces
##   where it landed and whom it hit (_land_rpc). Every peer animates the arc from _throw_rpc.
##   Fire: puddles (_puddle_rpc, _puddle_fire_rpc, _puddle_gone_rpc) and player states
##   (_status_rpc: wet, dry, singed, burning). Speed effects read those states, so the peer that
##   moves a player slows it down itself.

## Every peer: someone threw (for tests; a point-blank throw can land before a frame shows it).
signal item_thrown(kind: String, thrower_id: int)
## Host: a thrown item came down (for tests). hit_id is NOBODY for the floor or a wall.
signal item_landed(kind: String, at: Vector3, hit_id: int, thrower_id: int)
## Host: a push reached this player (for tests).
signal player_pushed(pusher_id: int, victim_id: int)
## Host: something fell on this player (for tests).
signal player_stunned(id: int)

const ROOM := Vector2(13.0, 9.0)  # floor size (x, z), metres
const WALL_H := 1.1
const TABLES := [Vector3(-3.2, 0, -0.6), Vector3(3.2, 0, -0.6), Vector3(0, 0, 1.9), Vector3(-4.4, 0, 2.6), Vector3(4.4, 0, 2.6)]
## Where items and sudden-death puddles may appear (the open floor in front of the bar).
const ITEM_AREA := Rect2(-5.8, -2.9, 11.6, 6.9)

const VODKA := "vodka"
const MATCHES := "matches"
const PICKUP_RADIUS := 0.75
const THROW_DISTANCE := 5.0
const THROW_SECONDS := 0.5
const THROW_FROM_HEIGHT := 1.15
const THROW_ARC_HEIGHT := 0.7  # extra height at the middle of the throw
const HIT_RADIUS := 0.6
const THROW_COOLDOWN_MS := 300
## A missing item of each kind drops this often. Matches come faster: each one is used up in a single
## throw, and a floor of bottles with nothing to light them stalls the round.
const RESPAWN_SECONDS := {VODKA: 2.5, MATCHES: 1.0}

const FALL_HEIGHT := 9.0  # items drop from above the top of the screen
const FALL_S := 1.1
const FALL_STAGGER_S := 0.12  # between the first items, which fall during the countdown
const SHADOW_RADIUS := 0.42
const BONK_RADIUS := 0.55  # a falling item this close to a player lands on them
const STUN_S := 0.9

const PUSH_RANGE := 1.3
const PUSH_CONE := 0.35  # dot product: about 70 degrees either side of the way you face
const PUSH_SPEED := 6.0  # knockback; ArenaPlayer.KNOCK_DECAY eases it off over about 1.5 m
const PUSH_COOLDOWN_MS := 700
const PUSH_CREDIT_MS := 2000  # fire within this long of a push is the pusher's kill
const LOOSE_BLOCK_MS := 800  # a pushed player can't grab back the item they dropped at once

const PUDDLE_RADIUS := 0.75
const SPLASH_RADIUS := 0.55  # the puddle under a player a bottle hit
const MAX_PUDDLES := 16  # the oldest wet one dries up to make room
const PUDDLE_DRY_S := 25.0
const PUDDLE_BURN_S := 5.0
const SPREAD_DELAY_S := 0.25  # fire jumps to a touching puddle after this
const WET_S := 8.0
const SINGE_SLOW_S := 1.5
const SINGE_SLOW := 0.55
const SINGE_GRACE_S := 1.0  # after a singe, fire can't touch you for this long (time to get out)
const BURN_S := 1.5
const BURN_SPEED := 1.15
const CONTACT_RADIUS := 0.75  # a burning player sets fire to anyone this close
const SUDDEN_DEATH_S := 30.0
const SUDDEN_DEATH_EVERY_S := 1.6
const SUDDEN_DEATH_FUSE_S := 1.5  # a sudden-death puddle catches fire this long after it appears

## Player states (_status_rpc).
const DRY := "dry"
const WET := "wet"
const SINGED := "singed"
const BURNING := "burning"

const SND_CROWD := AUDIO + "bar_crowd_loop.ogg"
const SND_PICKUP_BOTTLE := [AUDIO + "bottle_pickup_1.ogg", AUDIO + "bottle_pickup_2.ogg"]
const SND_PICKUP_MATCHES := "res://audio/sfx/manufacture_gun_pickup_module.ogg"
const SND_THROW := "res://minigames/junk_platform/audio/junk platform throw debris.ogg"
const SND_STRIKE := AUDIO + "match_strike.ogg"
const SND_SMASH := AUDIO + "bottle_smash.ogg"
const SND_SPLASH := [AUDIO + "splash_1.ogg", AUDIO + "splash_2.ogg", AUDIO + "splash_3.ogg"]
const SND_IGNITE := AUDIO + "fire_ignite.ogg"
const SND_FIRE := AUDIO + "fire_loop.ogg"
const SND_CRACKLE := AUDIO + "crackle.ogg"
const SND_SCREAM := ["res://audio/unique/kato/kato scream1.ogg", "res://audio/unique/kato/kato scream2.ogg",
	"res://audio/unique/kato/kato scream3.ogg", "res://audio/unique/kato/kato scream4.ogg"]
const SND_ALARM := "res://minigames/junk_platform/audio/junk platform indicator alarm.ogg"
const SND_PUSH := "res://audio/unique/disco dodge/dd shove.ogg"
const SND_BONK := "res://minigames/junk_platform/audio/junk platform knocked down.ogg"
const SND_LAND_BOTTLE := [AUDIO + "glass_down_1.ogg", AUDIO + "glass_down_2.ogg", AUDIO + "glass_down_3.ogg"]
const SND_LAND_MATCHES := ["res://minigames/junk_platform/audio/debris foley/junk platform debris foley1.ogg",
	"res://minigames/junk_platform/audio/debris foley/junk platform debris foley2.ogg",
	"res://minigames/junk_platform/audio/debris foley/junk platform debris foley3.ogg"]
## A carried item hangs from the right fist (rig.hand(), whose +Y runs along the fingers), neck up.
## In the right hand (hand space, unscaled): the bottle hangs by its neck, the matches sit in the palm.
const HELD_POSITION := {VODKA: Vector3(0, 0.9, 0), MATCHES: Vector3(0, 0.32, 0)}
const HELD_ROTATION := Vector3(PI, 0, 0)
const FLOOR_SCALE := 1.8  # items lying about are drawn big so they read from the high camera
const SPIN_SPEED := 1.2  # radians a second, for items lying about

var _items_node: Node3D
var _fire_node: Node3D
var _flame_mesh: QuadMesh
var _drop_mesh: QuadMesh

## Every peer: item id -> {kind, node, holder (player id or NOBODY), flight ({from, to, t, ...}) or
## null, falling}, plus on the host {block_id, block_until}: who may not pick it up yet.
var items: Dictionary = {}
## Every peer: player id -> item id they carry.
var held: Dictionary = {}
## Every peer: puddle id -> {pos, radius, fire, node, disc, flames, light}, plus on the host
## {owner, until, ignite_at, ignite_owner} (times in ms).
var puddles: Dictionary = {}
## Every peer: player id -> {wet, singed, burning, slow_until, stun_until (ms, local clock), fx: {...}}.
var status: Dictionary = {}
var _shadow_mat: StandardMaterial3D

var _next_item_id: int = 1  # host
var _respawn_left: Dictionary = RESPAWN_SECONDS.duplicate()  # host: kind -> seconds to its next drop
var _last_throw_ms: Dictionary = {}  # host: player id -> time of their last throw
var _next_puddle_id: int = 1  # host
var _wet_until: Dictionary = {}  # host: player id -> ms
var _singed: Dictionary = {}  # host: player id -> true once singed this round
var _grace_until: Dictionary = {}  # host: player id -> ms
var _burning: Dictionary = {}  # host: player id -> {until, owner}
var _sudden_death: bool = false  # host
var _sudden_end_ms: int = 0  # host
var _sudden_next: float = 0.0  # host
var _stun_until: Dictionary = {}  # host: player id -> ms
var _pushed_by: Dictionary = {}  # host: player id -> [pusher id, until ms]
var _last_push_ms: Dictionary = {}  # host: player id -> time of their last push


func _ready() -> void:
	play_seconds = 90.0
	results_seconds = 4.0
	ambience_sound = SND_CROWD
	ambience_db = -20.0
	super._ready()


## Host: the first items, so every peer shows them during the countdown.
func make_round_params(_round_number: int, _total_rounds: int) -> Dictionary:
	var list: Array = []
	var taken: Array = []
	for kind in _starting_kinds():
		var at := _free_spot(taken)
		taken.append(at)
		list.append([_next_item_id, kind, at])
		_next_item_id += 1
	return {"items": list}


func on_round_params() -> void:
	super.on_round_params()
	var list: Array = params.get("items", [])
	for i in list.size():  # they rain in during the countdown, one after another
		_add_item(list[i][0], list[i][1], list[i][2], i * FALL_STAGGER_S, false)


func update_play(delta: float) -> void:
	for id in players:
		# One button: throw what you carry, or push with empty hands.
		if controls(id) and is_alive(id) and action_pressed(id) and not _is_stunned(id):
			var p: Node3D = players[id]
			if held.has(id):
				_throw_request_rpc.rpc_id(1, id, p.position, p.net_facing)
			else:
				_push_request_rpc.rpc_id(1, id, p.position, p.net_facing)
	_animate_flights(delta)
	_animate_fire()
	for id in players:  # a singed player limps while slowed
		players[id].run_anim = "run_hurt" if Time.get_ticks_msec() < int(_status_of(id).slow_until) else ArenaPlayer.RUN_ANIM
	if multiplayer.is_server() and not round_over:
		_host_pickups()
		_host_flights()
		_host_fire()
		for kind in _respawn_left:
			_respawn_left[kind] -= delta
			if _respawn_left[kind] <= 0.0:
				_respawn_left[kind] = RESPAWN_SECONDS[kind]
				_host_respawn(kind)
		if _sudden_death:
			_host_sudden_death(delta)


func speed_factor(id: int) -> float:
	var s: Dictionary = status.get(id, {})
	if _is_stunned(id):
		return 0.0
	if s.get("burning", false):
		return BURN_SPEED
	if Time.get_ticks_msec() < int(s.get("slow_until", 0)):
		return SINGE_SLOW
	return 1.0


## Every peer: something fell on this player a moment ago (no moving, throwing or pushing).
func _is_stunned(id: int) -> bool:
	return Time.get_ticks_msec() < int(status.get(id, {}).get("stun_until", 0))


func on_player_left(id: int) -> void:
	if held.has(id):
		_drop_held(id)
	if multiplayer.is_server():
		_burning.erase(id)
		_wet_until.erase(id)
	super.on_player_left(id)


## Time's up with two or more standing: sudden death.
func on_time_up() -> void:
	if alive_ids().size() <= 1:
		end_with_survivors()
		return
	_sudden_death = true
	_sudden_end_ms = Time.get_ticks_msec() + int(SUDDEN_DEATH_S * 1000.0)
	_sudden_death_rpc.rpc()


func on_killed(id: int, killer_id: int, cause: String) -> void:
	_burning.erase(id)
	_wet_until.erase(id)
	if cause == "self":
		malort_event.emit(id, 2, "set yourself on fire", false)
	else:
		malort_event.emit(id, 1, "burned", false)
	if killer_id != NOBODY and killer_id != id:
		malort_event.emit(killer_id, 1, "kill", true)


func on_survivor(id: int) -> void:
	malort_event.emit(id, 1, "last one standing", true)


func on_death_shown(id: int, _cause: String) -> void:
	if held.has(id):
		_drop_held(id)
	var p: Node3D = players.get(id)
	if p == null:
		return
	_overlay(p, material(Color(0.04, 0.03, 0.025), 0.85))  # charred
	var s: Dictionary = _status_of(id)
	if s.fx.has("drips"):
		s.fx.drips.emitting = false
	if s.fx.has("flames"):
		get_tree().create_timer(0.7).timeout.connect(func() -> void:
			if is_instance_valid(s.fx.flames):
				s.fx.flames.emitting = false
				s.fx.light.visible = false)
		stop_sound(s.fx.get("sound"), 1.0)
	_smoke(p, Vector3(0, 0.5, 0), 24)


## Host, when a thrown item comes down (hit_id is NOBODY for the floor or a wall).
func on_item_landed(kind: String, at: Vector3, hit_id: int, thrower_id: int) -> void:
	if kind == VODKA:
		if hit_id != NOBODY:
			_make_wet(hit_id)
			_add_puddle(players[hit_id].position, SPLASH_RADIUS)
		else:
			_add_puddle(at, PUDDLE_RADIUS)
		return
	if hit_id != NOBODY:
		_fire_contact(hit_id, thrower_id)
		return
	var lit := false
	for pid in puddles:
		var p: Dictionary = puddles[pid]
		if not p.fire and _flat(at).distance_to(_flat(p.pos)) < p.radius + 0.15:
			_ignite_puddle(pid, thrower_id)
			lit = true
	if not lit:
		_fizzle_rpc.rpc(at)


# --- Items (host) ----------------------------------------------------------------------------

## How many of each item should be lying around (or carried): plenty of vodka, a box of matches each.
func _targets() -> Dictionary:
	var n := player_ids.size()
	return {VODKA: n + 2, MATCHES: maxi(3, n)}


## Every item the round starts with.
func _starting_kinds() -> Array:
	var out: Array = []
	var targets := _targets()
	for kind in targets:
		for i in targets[kind]:
			out.append(kind)
	return out


func _random_spot() -> Vector3:
	return Vector3(randf_range(ITEM_AREA.position.x, ITEM_AREA.end.x), 0.0,
		randf_range(ITEM_AREA.position.y, ITEM_AREA.end.y))


## A random open spot on the floor, clear of tables, items and fire (and players, unless it's a
## drop mid-round: those may land on someone, who has the shadow as warning).
func _free_spot(avoid: Array, avoid_players: bool = true) -> Vector3:
	var best := Vector3.ZERO
	for attempt in 30:
		var at := _random_spot()
		var ok := true
		for t in TABLES:
			if absf(at.x - t.x) < 0.95 and absf(at.z - t.z) < 0.95:
				ok = false
		for other in avoid:
			if _flat(at).distance_to(_flat(other)) < 0.9:
				ok = false
		for id in players:
			if avoid_players and _flat(at).distance_to(_flat(players[id].position)) < 1.3:
				ok = false
		for pid in puddles:
			if puddles[pid].fire and _flat(at).distance_to(_flat(puddles[pid].pos)) < puddles[pid].radius + 0.3:
				ok = false
		best = at
		if ok:
			break
	return best


## Host: drops one item of this kind if the floor and hands are short of it.
func _host_respawn(kind: String) -> void:
	var count := 0
	var taken: Array = []
	for item_id in items:
		var item: Dictionary = items[item_id]
		if item.kind == kind:
			count += 1
		taken.append(item.node.position)
	if count >= int(_targets()[kind]):
		return
	_spawn_item_rpc.rpc(_next_item_id, kind, _free_spot(taken, false))
	_next_item_id += 1


func _host_pickups() -> void:
	var now := Time.get_ticks_msec()
	for id in players:
		if held.has(id) or not is_alive(id) or now < int(_stun_until.get(id, 0)):
			continue
		var at := _flat(players[id].position)
		for item_id in items:
			var item: Dictionary = items[item_id]
			if item.holder != NOBODY or item.flight != null or item.falling:
				continue
			if item.get("block_id", NOBODY) == id and now < int(item.get("block_until", 0)):
				continue
			if at.distance_to(_flat(item.node.position)) < PICKUP_RADIUS:
				_pickup_rpc.rpc(item_id, id)
				break


## Host: a dropped item came down. Anyone under it is stunned, and it bounces off them.
func _host_item_down(item_id: int) -> void:
	var item: Dictionary = items.get(item_id, {})
	if item.is_empty() or round_over or not playing:
		return
	var at: Vector3 = item.node.position
	var bonked := _host_bonk(at)
	if bonked != NOBODY:
		var away := _flat(at) - _flat(players[bonked].position)
		away = away.normalized() if away.length() > 0.05 else Vector2.RIGHT.rotated(randf() * TAU)
		var to: Vector3 = players[bonked].position + Vector3(away.x, 0.0, away.y) * (BONK_RADIUS + 0.45)
		to.x = clampf(to.x, -ROOM.x / 2.0 + 0.3, ROOM.x / 2.0 - 0.3)
		to.z = clampf(to.z, -ROOM.y / 2.0 + 0.3, ROOM.y / 2.0 - 0.3)
		_bounce_rpc.rpc(item_id, Vector3(to.x, 0.0, to.z))


## Host: stun everyone alive within BONK_RADIUS of where something fell. Returns the closest, or NOBODY.
func _host_bonk(at: Vector3) -> int:
	var closest := NOBODY
	var best := BONK_RADIUS
	for id in alive_ids():
		var d := _flat(at).distance_to(_flat(players[id].position))
		if d < BONK_RADIUS:
			_stun_until[id] = Time.get_ticks_msec() + int(STUN_S * 1000.0)
			_stun_rpc.rpc(id)
			player_stunned.emit(id)
			if d < best:
				best = d
				closest = id
	return closest


## Host: the push lands on whoever is just in front of the pusher.
func _push_victims(pusher: int, from: Vector3, facing: float) -> Dictionary:
	var ahead := Vector2(sin(facing), cos(facing))
	var hits := {}  # victim id -> direction they're shoved
	for id in alive_ids():
		if id == pusher:
			continue
		var to := _flat(players[id].position) - _flat(from)
		if to.length() > PUSH_RANGE:
			continue
		if to.length() > 0.25 and to.normalized().dot(ahead) < PUSH_CONE:
			continue
		var dir := to.normalized() if to.length() > 0.25 else ahead
		hits[id] = Vector3(dir.x, 0.0, dir.y)
	return hits


## Host: move thrown items along their arcs; stop them at walls, tables and players.
func _host_flights() -> void:
	var space := world.get_world_3d().direct_space_state  # the minigame root isn't a Node3D
	for item_id in items.keys():
		var item: Dictionary = items[item_id]
		if item.flight == null:
			continue
		var f: Dictionary = item.flight
		var before := _arc(f, f.host_t)
		f.host_t = minf(1.0, f.host_t + get_process_delta_time() / THROW_SECONDS)
		var now := _arc(f, f.host_t)
		# Players: anyone alive but the thrower, within reach of the item at body height.
		for id in players:
			if id == f.thrower or not is_alive(id) or now.y > 2.0:
				continue
			if _flat(now).distance_to(_flat(players[id].position)) < HIT_RADIUS:
				_land(item_id, players[id].position, id)
				break
		if not items.has(item_id):
			continue
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(before, now, LAYER_WORLD))
		if not hit.is_empty():
			var back: Vector3 = hit.position - (now - before).normalized() * 0.15
			_land(item_id, Vector3(back.x, 0.0, back.z), NOBODY)
		elif f.host_t >= 1.0:
			_land(item_id, Vector3(now.x, 0.0, now.z), NOBODY)


func _land(item_id: int, at: Vector3, hit_id: int) -> void:
	var item: Dictionary = items[item_id]
	var kind: String = item.kind
	var thrower: int = item.flight.thrower
	at.x = clampf(at.x, -ROOM.x / 2.0 + 0.2, ROOM.x / 2.0 - 0.2)
	at.z = clampf(at.z, -ROOM.y / 2.0 + 0.2, ROOM.y / 2.0 - 0.2)
	_land_rpc.rpc(item_id, at, hit_id)
	on_item_landed(kind, at, hit_id, thrower)
	item_landed.emit(kind, at, hit_id, thrower)


## Put down what this player carries, at their feet (or at `where`, the host's view of them).
func _drop_held(id: int, where = null) -> void:
	var item_id: int = held[id]
	held.erase(id)
	var item: Dictionary = items.get(item_id, {})
	if item.is_empty():
		return
	item.holder = NOBODY
	item.node.get_node("Ring").visible = true
	var at: Vector3 = where if where != null else (players[id].position if players.has(id) else item.node.global_position)
	item.node.reparent(_items_node, false)
	item.node.position = Vector3(at.x, 0.0, at.z)
	item.node.rotation = Vector3.ZERO
	item.node.scale = Vector3.ONE * FLOOR_SCALE


# --- Fire (host) -----------------------------------------------------------------------------

func _add_puddle(at: Vector3, radius: float, fuse: float = 0.0) -> int:
	var wet: Array = puddles.keys().filter(func(pid): return not puddles[pid].fire)
	if puddles.size() >= MAX_PUDDLES and not wet.is_empty():
		_puddle_gone_rpc.rpc(wet.min(), false)  # ids grow, so the smallest is the oldest
	var pid := _next_puddle_id
	_next_puddle_id += 1
	_puddle_rpc.rpc(pid, Vector3(at.x, 0.0, at.z), radius, fuse)  # call_local: the entry exists after this
	var p: Dictionary = puddles[pid]
	p.owner = NOBODY
	p.until = Time.get_ticks_msec() + int(PUDDLE_DRY_S * 1000.0)
	p.ignite_at = Time.get_ticks_msec() + int(fuse * 1000.0) if fuse > 0.0 else 0
	p.ignite_owner = NOBODY
	return pid


func _ignite_puddle(pid: int, owner: int) -> void:
	var p: Dictionary = puddles.get(pid, {})
	if p.is_empty() or p.fire:
		return
	p.owner = owner
	p.until = Time.get_ticks_msec() + int(PUDDLE_BURN_S * 1000.0)
	_puddle_fire_rpc.rpc(pid)


func _make_wet(id: int) -> void:
	if not is_alive(id) or _burning.has(id):
		return
	var was := _wet_until.has(id)
	_wet_until[id] = Time.get_ticks_msec() + int(WET_S * 1000.0)
	if not was:
		_status_rpc.rpc(id, WET)


## Fire touches a player. owner is whoever started that fire (credited with the kill).
func _fire_contact(id: int, owner: int) -> void:
	var now := Time.get_ticks_msec()
	if not is_alive(id) or _burning.has(id) or now < int(_grace_until.get(id, 0)):
		return
	var pushed: Array = _pushed_by.get(id, [])
	if not pushed.is_empty() and now < int(pushed[1]):
		owner = pushed[0]  # shoved into it: the pusher's kill
	if _wet_until.has(id) or _singed.has(id):
		_wet_until.erase(id)
		_burning[id] = {"until": now + int(BURN_S * 1000.0), "owner": owner}
		_status_rpc.rpc(id, BURNING)
	else:
		_singed[id] = true
		_grace_until[id] = now + int(SINGE_GRACE_S * 1000.0)
		_status_rpc.rpc(id, SINGED)


func _host_fire() -> void:
	var now := Time.get_ticks_msec()
	for pid in puddles.keys():
		var p: Dictionary = puddles[pid]
		if p.fire:
			if now > p.until:
				_puddle_gone_rpc.rpc(pid, true)
				continue
			for qid in puddles:  # spread to touching puddles, a moment later
				var q: Dictionary = puddles[qid]
				if not q.fire and q.ignite_at == 0 and _flat(p.pos).distance_to(_flat(q.pos)) < p.radius + q.radius:
					q.ignite_at = now + int(SPREAD_DELAY_S * 1000.0)
					q.ignite_owner = p.owner
		elif p.ignite_at > 0 and now >= p.ignite_at:
			_ignite_puddle(pid, p.ignite_owner)
		elif now > p.until:
			_puddle_gone_rpc.rpc(pid, false)
	for id in alive_ids():
		var at := _flat(players[id].position)
		if _burning.has(id):
			var b: Dictionary = _burning[id]
			if now >= b.until:
				kill(id, b.owner, "self" if b.owner == id else "burned")
				continue
			for other in alive_ids():
				if other != id and _flat(players[other].position).distance_to(at) < CONTACT_RADIUS:
					_fire_contact(other, b.owner)
			for pid in puddles:
				if not puddles[pid].fire and at.distance_to(_flat(puddles[pid].pos)) < puddles[pid].radius:
					_ignite_puddle(pid, b.owner)
			continue
		for pid in puddles:
			var p: Dictionary = puddles[pid]
			if at.distance_to(_flat(p.pos)) < p.radius:
				if p.fire:
					_fire_contact(id, p.owner)
				else:
					_make_wet(id)
		if _wet_until.has(id) and now > int(_wet_until[id]):
			_wet_until.erase(id)
			_status_rpc.rpc(id, DRY)


func _host_sudden_death(delta: float) -> void:
	if Time.get_ticks_msec() > _sudden_end_ms:
		_sudden_death = false
		end_with_survivors()
		return
	_sudden_next -= delta
	if _sudden_next > 0.0:
		return
	_sudden_next = SUDDEN_DEATH_EVERY_S
	_sky_bottle_rpc.rpc(_random_spot())  # it smashes into a puddle that catches fire


## Host: a sudden-death bottle hit the floor.
func _host_sky_bottle_down(at: Vector3) -> void:
	if round_over:
		return
	_host_bonk(at)
	_add_puddle(at, PUDDLE_RADIUS, SUDDEN_DEATH_FUSE_S)


# --- Every peer --------------------------------------------------------------------------------

## A new item drops from the sky onto `at`, after `delay`. bonks: the host checks who it lands on.
func _add_item(item_id: int, kind: String, at: Vector3, delay: float, bonks: bool) -> void:
	var node := Node3D.new()
	node.name = "Item%d" % item_id
	node.rotation.y = randf() * TAU
	node.scale = Vector3.ONE * FLOOR_SCALE
	_items_node.add_child(node)
	if kind == VODKA:
		props.vodka_bottle(node)
	else:
		props.matchbox(node)
	# A soft ring on the floor so items read from the high camera: blue for vodka, orange for fire.
	var ring := cylinder(node, 0.2, 0.01, Vector3(0, 0.006, 0),
		material(Color(0.35, 0.7, 1.0) if kind == VODKA else Color(1.0, 0.45, 0.1), 0.35, 0.6))
	ring.name = "Ring"
	ring.visible = false
	items[item_id] = {"kind": kind, "node": node, "holder": NOBODY, "flight": null, "falling": true}
	_drop_from_sky(node, at, delay, _item_down.bind(item_id, bonks))


## Every peer: an item hit the floor.
func _item_down(item_id: int, bonks: bool) -> void:
	var item: Dictionary = items.get(item_id, {})
	if item.is_empty():
		return
	item.falling = false
	item.node.get_node("Ring").visible = true
	sfx(SND_LAND_BOTTLE if item.kind == VODKA else SND_LAND_MATCHES, item.node, -8.0)
	if bonks and multiplayer.is_server():
		_host_item_down(item_id)


## Every peer: drop `node` from FALL_HEIGHT onto `at`, tumbling, with a shadow on the floor that
## grows as it comes (as in the game's junk-throwing minigame), then call `landed`.
func _drop_from_sky(node: Node3D, at: Vector3, delay: float, landed: Callable) -> void:
	node.position = at + Vector3.UP * FALL_HEIGHT
	if _shadow_mat == null:
		_shadow_mat = material(Color(0.0, 0.0, 0.0), 0.72)
	var shadow := cylinder(_items_node, SHADOW_RADIUS, 0.01, Vector3(at.x, 0.009, at.z), _shadow_mat)
	shadow.scale = Vector3(0.15, 1.0, 0.15)
	var tumble := Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized()
	var tween := create_tween()
	if delay > 0.0:
		tween.tween_interval(delay)
	tween.tween_method(func(t: float) -> void:
		if not is_instance_valid(node):
			return
		node.position.y = at.y + FALL_HEIGHT * (1.0 - t * t)  # speeding up, like a real fall
		node.rotation.x = tumble.x * TAU * 2.0 * t  # whole turns, so it lands upright
		node.rotation.z = tumble.z * TAU * 2.0 * t
		shadow.scale = Vector3(lerpf(0.15, 1.0, t), 1.0, lerpf(0.15, 1.0, t)), 0.0, 1.0, FALL_S)
	tween.tween_callback(func() -> void:
		shadow.queue_free()
		if is_instance_valid(node):
			node.rotation = Vector3(0.0, node.rotation.y, 0.0)
			landed.call())


func _animate_flights(_delta: float) -> void:
	for item_id in items:
		var item: Dictionary = items[item_id]
		if item.flight != null:
			var f: Dictionary = item.flight
			f.t = minf(1.0, f.t + get_process_delta_time() / THROW_SECONDS)
			item.node.position = _arc(f, f.t)
			item.node.rotation.x += get_process_delta_time() * 14.0
		elif item.holder == NOBODY:
			item.node.rotation.y += get_process_delta_time() * SPIN_SPEED
			var ring: Node3D = item.node.get_node_or_null("Ring")
			if ring:
				ring.scale = Vector3.ONE * (1.0 + 0.12 * sin(Time.get_ticks_msec() / 220.0))


## Flicker the fire lights.
func _animate_fire() -> void:
	var t := Time.get_ticks_msec() / 1000.0
	for pid in puddles:
		var light: OmniLight3D = puddles[pid].get("light")
		if light:
			light.light_energy = 1.6 + 0.5 * sin(t * 23.0 + pid) + 0.3 * sin(t * 37.0 + pid * 2.0)


func _arc(f: Dictionary, t: float) -> Vector3:
	var p: Vector3 = f.from.lerp(f.to, t)
	p.y += 4.0 * THROW_ARC_HEIGHT * t * (1.0 - t)
	return p


static func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


func _status_of(id: int) -> Dictionary:
	if not status.has(id):
		status[id] = {"wet": false, "singed": false, "burning": false, "slow_until": 0, "stun_until": 0, "fx": {}}
	return status[id]


## Show a player's state: name tag text, a tint over the character, drips or flames.
func _show_status(id: int) -> void:
	var p: Node3D = players.get(id)
	if p == null or not p.alive:
		return
	var s := _status_of(id)
	if s.burning:
		p.set_status("ON FIRE!")
		_overlay(p, material(Color(1.0, 0.4, 0.05), 0.45, 1.5))
	elif s.wet:
		p.set_status("WET")
		_overlay(p, material(Color(0.4, 0.65, 1.0), 0.35, 0.3))
	else:
		p.set_status("SINGED" if s.singed else "")
		_overlay(p, material(Color(0.1, 0.07, 0.05), 0.35) if s.singed else null)
	if _is_stunned(id) and not s.burning:
		p.set_status("DAZED")
	if s.wet and not s.fx.has("drips"):
		s.fx.drips = _drips(p)
	if s.fx.has("drips"):
		s.fx.drips.emitting = s.wet
	if s.burning and not s.fx.has("flames"):
		s.fx.flames = _flames(p, Vector3(0.22, 0.6, 0.22), 48)
		s.fx.flames.position.y = 0.9
		s.fx.light = _fire_light(p, Vector3(0, 1.2, 0))


func _overlay(p: Node3D, mat: Material) -> void:
	var mesh: GeometryInstance3D = p.model.get_node_or_null("Armature/Skeleton3D/character mesh")
	if mesh:
		mesh.material_overlay = mat


func _fire_light(parent: Node3D, pos: Vector3) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = pos
	light.omni_range = 3.2
	light.light_energy = 1.8
	light.light_color = Color(1.0, 0.5, 0.15)
	parent.add_child(light)
	return light


func _quad(size: Vector2, additive: bool) -> QuadMesh:
	var quad := QuadMesh.new()
	quad.size = size
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	if additive:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	quad.material = mat
	return quad


func _particles(parent: Node3D, mesh: Mesh, amount: int, lifetime: float, extents: Vector3,
		gravity: Vector3, speed: Vector2, colors: Array) -> CPUParticles3D:
	var fx := CPUParticles3D.new()
	fx.mesh = mesh
	fx.amount = amount
	fx.lifetime = lifetime
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	fx.emission_box_extents = extents
	fx.direction = Vector3.UP
	fx.spread = 20.0
	fx.gravity = gravity
	fx.initial_velocity_min = speed.x
	fx.initial_velocity_max = speed.y
	fx.scale_amount_min = 0.7
	fx.scale_amount_max = 1.3
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.6))
	curve.add_point(Vector2(0.3, 1.0))
	curve.add_point(Vector2(1.0, 0.15))
	fx.scale_amount_curve = curve
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	ramp.colors = PackedColorArray(colors)
	fx.color_ramp = ramp
	parent.add_child(fx)
	return fx


func _flames(parent: Node3D, extents: Vector3, amount: int) -> CPUParticles3D:
	if _flame_mesh == null:
		_flame_mesh = _quad(Vector2(0.2, 0.28), true)
	return _particles(parent, _flame_mesh, amount, 0.55, extents, Vector3(0, 3.0, 0), Vector2(0.3, 0.9),
		[Color(1.0, 0.9, 0.45, 0.95), Color(1.0, 0.45, 0.1, 0.8), Color(0.7, 0.08, 0.0, 0.0)])


func _drips(parent: Node3D) -> CPUParticles3D:
	if _drop_mesh == null:
		_drop_mesh = _quad(Vector2(0.05, 0.08), false)
	var fx := _particles(parent, _drop_mesh, 10, 0.5, Vector3(0.22, 0.3, 0.22), Vector3(0, -7.0, 0), Vector2(0.0, 0.2),
		[Color(0.7, 0.85, 1.0, 0.9), Color(0.6, 0.8, 1.0, 0.7), Color(0.5, 0.7, 1.0, 0.0)])
	fx.position.y = 1.1
	return fx


## A one-off puff of smoke (singes, deaths, fizzled matches).
func _smoke(parent: Node3D, pos: Vector3, amount: int) -> void:
	var fx := _particles(parent, _quad(Vector2(0.3, 0.3), false), amount, 1.1, Vector3(0.2, 0.2, 0.2),
		Vector3(0, 1.2, 0), Vector2(0.2, 0.6),
		[Color(0.35, 0.33, 0.3, 0.7), Color(0.3, 0.28, 0.26, 0.45), Color(0.25, 0.25, 0.25, 0.0)])
	fx.position = pos
	fx.one_shot = true
	fx.explosiveness = 0.7
	fx.emitting = true
	get_tree().create_timer(1.6).timeout.connect(fx.queue_free)


# --- RPCs ------------------------------------------------------------------------------------

@rpc("authority", "call_local", "reliable")
func _spawn_item_rpc(item_id: int, kind: String, at: Vector3) -> void:
	_add_item(item_id, kind, at, 0.0, true)


## An item that fell on someone bounces off them to `to`.
@rpc("authority", "call_local", "reliable")
func _bounce_rpc(item_id: int, to: Vector3) -> void:
	var item: Dictionary = items.get(item_id, {})
	if item.is_empty() or item.holder != NOBODY:
		return
	var node: Node3D = item.node
	var from := node.position
	create_tween().tween_method(func(t: float) -> void:
		if is_instance_valid(node) and items.has(item_id) and items[item_id].holder == NOBODY:
			node.position = from.lerp(to, t) + Vector3.UP * 0.6 * 4.0 * t * (1.0 - t), 0.0, 1.0, 0.35)


## Something fell on this player: dazed for STUN_S.
@rpc("authority", "call_local", "reliable")
func _stun_rpc(id: int) -> void:
	var s := _status_of(id)
	s.stun_until = Time.get_ticks_msec() + int(STUN_S * 1000.0)
	var p: Node3D = players.get(id)
	if p == null or not p.alive:
		return
	sfx(SND_BONK, p, -2.0)
	p.rig.action("flinch", 1.0, 0.05, 0.4)
	_smoke(p, Vector3(0, 1.9, 0), 10)
	_show_status(id)
	get_tree().create_timer(STUN_S).timeout.connect(_show_status.bind(id))


## A sudden-death bottle falls from the sky and smashes where it lands.
@rpc("authority", "call_local", "reliable")
func _sky_bottle_rpc(at: Vector3) -> void:
	var node := Node3D.new()
	node.scale = Vector3.ONE * FLOOR_SCALE
	node.rotation.y = randf() * TAU
	_items_node.add_child(node)
	props.vodka_bottle(node)
	_drop_from_sky(node, at, 0.0, func() -> void:
		sfx(SND_SMASH, at, -4.0)
		node.queue_free()
		if multiplayer.is_server():
			_host_sky_bottle_down(at))


## Controlling peer -> host: push with empty hands, from here, this way.
@rpc("any_peer", "call_local", "reliable")
func _push_request_rpc(player_id: int, from: Vector3, facing: float) -> void:
	if not multiplayer.is_server() or round_over or not playing:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not GameManager.local_game and sender != player_id and sender != 0:
		return  # online, only a player's own peer pushes for them
	var now := Time.get_ticks_msec()
	if held.has(player_id) or not is_alive(player_id) or now < int(_stun_until.get(player_id, 0)):
		return
	if now - int(_last_push_ms.get(player_id, -PUSH_COOLDOWN_MS)) < PUSH_COOLDOWN_MS:
		return
	_last_push_ms[player_id] = now
	var ours: Vector3 = players[player_id].position
	if _flat(from).distance_to(_flat(ours)) > 1.5:
		from = ours
	var hits := _push_victims(player_id, from, facing)
	_push_rpc.rpc(player_id, hits)
	for id in hits:
		_pushed_by[id] = [player_id, now + PUSH_CREDIT_MS]
		player_pushed.emit(player_id, id)
		if held.has(id):
			var item: Dictionary = items[held[id]]
			item.block_id = id
			item.block_until = now + LOOSE_BLOCK_MS
			_knock_loose_rpc.rpc(id, players[id].position)


## Every peer: the pusher shoves; each victim's own peer (which moves them) knocks them back.
@rpc("authority", "call_local", "reliable")
func _push_rpc(pusher: int, hits: Dictionary) -> void:
	var p: Node3D = players.get(pusher)
	if p:
		p.rig.shove()
		sfx(SND_PUSH, p, -2.0 if hits.is_empty() else 2.0, 1.15 if hits.is_empty() else 1.0)
	for id in hits:
		var victim: Node3D = players.get(id)
		if victim == null or not victim.alive:
			continue
		victim.rig.stagger()
		if victim.is_multiplayer_authority():
			victim.knock(hits[id] * PUSH_SPEED)


## A push knocked what this player carried out of their hands, at `at` (the host's view of them).
@rpc("authority", "call_local", "reliable")
func _knock_loose_rpc(id: int, at: Vector3) -> void:
	if not held.has(id):
		return
	var item_id: int = held[id]
	_drop_held(id, at)
	var item: Dictionary = items.get(item_id, {})
	if item.is_empty():
		return
	sfx(SND_LAND_BOTTLE if item.kind == VODKA else SND_LAND_MATCHES, at, -6.0)
	var node: Node3D = item.node
	create_tween().tween_method(func(t: float) -> void:  # it pops out of their hands, lands at their feet
		if is_instance_valid(node) and items.has(item_id) and items[item_id].holder == NOBODY:
			node.position.y = 0.5 * 4.0 * t * (1.0 - t), 0.0, 1.0, 0.3)


@rpc("authority", "call_local", "reliable")
func _pickup_rpc(item_id: int, player_id: int) -> void:
	var item: Dictionary = items.get(item_id, {})
	var p: Node3D = players.get(player_id)
	if item.is_empty() or p == null:
		return
	item.holder = player_id
	held[player_id] = item_id
	var ring: Node = item.node.get_node_or_null("Ring")
	if ring:
		ring.visible = false
	item.node.reparent(p.rig.hand("R"), false)
	item.node.position = HELD_POSITION[item.kind]
	item.node.rotation = HELD_ROTATION
	item.node.scale = Vector3.ONE / CHARACTER_SCALE  # the hand is scaled with the character
	sfx(SND_PICKUP_BOTTLE if item.kind == VODKA else SND_PICKUP_MATCHES, p, -6.0)


## Controlling peer -> host: throw what this player carries, from here, this way.
@rpc("any_peer", "call_local", "reliable")
func _throw_request_rpc(player_id: int, from: Vector3, facing: float) -> void:
	if not multiplayer.is_server() or round_over or not playing:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not GameManager.local_game and sender != player_id and sender != 0:
		return  # online, only a player's own peer throws for them
	if not held.has(player_id) or not is_alive(player_id):
		return
	var now := Time.get_ticks_msec()
	if now - int(_last_throw_ms.get(player_id, -THROW_COOLDOWN_MS)) < THROW_COOLDOWN_MS:
		return
	_last_throw_ms[player_id] = now
	# Trust the thrower's view of where they stand (it's ahead of ours) unless it's far off.
	var ours: Vector3 = players[player_id].position
	if _flat(from).distance_to(_flat(ours)) > 1.5:
		from = ours
	var dir := Vector3(sin(facing), 0.0, cos(facing))
	var start := Vector3(from.x, THROW_FROM_HEIGHT, from.z) + dir * 0.35
	var end := Vector3(from.x, 0.05, from.z) + dir * THROW_DISTANCE
	_throw_rpc.rpc(held[player_id], player_id, start, end)


@rpc("authority", "call_local", "reliable")
func _throw_rpc(item_id: int, player_id: int, from: Vector3, to: Vector3) -> void:
	held.erase(player_id)
	var item: Dictionary = items.get(item_id, {})
	if item.is_empty():
		return
	item.holder = NOBODY
	item.node.reparent(_items_node, false)
	item.node.position = from
	item.node.rotation = Vector3.ZERO
	item.node.scale = Vector3.ONE
	item.flight = {"from": from, "to": to, "t": 0.0, "host_t": 0.0, "thrower": player_id}
	item_thrown.emit(item.kind, player_id)
	var p: Node3D = players.get(player_id)
	if p:
		p.rig.throw()
		sfx(SND_THROW, p, -4.0)
		if item.kind == MATCHES:
			sfx(SND_STRIKE, p, -4.0)


@rpc("authority", "call_local", "reliable")
func _land_rpc(item_id: int, at: Vector3, _hit_id: int) -> void:
	var item: Dictionary = items.get(item_id, {})
	items.erase(item_id)
	if item.is_empty():
		return
	if item.kind == VODKA:
		sfx(SND_SMASH, at, -2.0)
		sfx(SND_SPLASH, at, -8.0)
	item.node.queue_free()


@rpc("authority", "call_local", "reliable")
func _fizzle_rpc(at: Vector3) -> void:
	_smoke(_fire_node, at + Vector3(0, 0.15, 0), 8)
	sfx(SND_CRACKLE, at, -12.0, 1.4)


@rpc("authority", "call_local", "reliable")
## fuse > 0: it will catch fire by itself after that many seconds (sudden death), so it pulses.
func _puddle_rpc(pid: int, at: Vector3, radius: float, fuse: float) -> void:
	var node := Node3D.new()
	node.name = "Puddle%d" % pid
	node.position = at
	_fire_node.add_child(node)
	# Slightly different heights so overlapping puddles don't flicker through each other.
	var mat := material(Color(0.55, 0.75, 0.95), 0.45, 0.15)
	var disc := cylinder(node, radius, 0.01, Vector3(0, 0.006 + 0.0012 * (pid % 8), 0), mat)
	if fuse > 0.0:
		var pulse := create_tween().set_loops(maxi(1, int(fuse / 0.3)))
		pulse.tween_property(mat, "albedo_color", Color(1.0, 0.5, 0.15, 0.6), 0.15)
		pulse.tween_property(mat, "albedo_color", Color(0.55, 0.75, 0.95, 0.45), 0.15)
	disc.scale = Vector3(0.3, 1.0, 0.3)
	create_tween().tween_property(disc, "scale", Vector3.ONE, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	puddles[pid] = {"pos": at, "radius": radius, "fire": false, "node": node, "disc": disc}


@rpc("authority", "call_local", "reliable")
func _puddle_fire_rpc(pid: int) -> void:
	var p: Dictionary = puddles.get(pid, {})
	if p.is_empty():
		return
	p.fire = true
	p.disc.material_override = material(Color(1.0, 0.45, 0.1), 0.7, 1.4)
	p.flames = _flames(p.node, Vector3(p.radius * 0.7, 0.05, p.radius * 0.7), int(36 * p.radius))
	p.light = _fire_light(p.node, Vector3(0, 0.8, 0))
	sfx(SND_IGNITE, p.node, -4.0)
	p.sound = sfx_loop(SND_FIRE, p.node, -10.0, randf_range(0.9, 1.1))


## A puddle dried up, or burnt out (which leaves a scorch mark for a few seconds).
@rpc("authority", "call_local", "reliable")
func _puddle_gone_rpc(pid: int, burnt: bool) -> void:
	var p: Dictionary = puddles.get(pid, {})
	puddles.erase(pid)
	if p.is_empty():
		return
	var tween := create_tween()
	if burnt:
		p.flames.emitting = false
		p.light.queue_free()
		stop_sound(p.get("sound"), 0.8)
		var scorch := material(Color(0.05, 0.04, 0.03), 0.6)
		p.disc.material_override = scorch
		tween.tween_property(scorch, "albedo_color:a", 0.0, 4.0).set_delay(1.0)
	else:
		tween.tween_property(p.disc, "scale", Vector3(0.05, 1.0, 0.05), 0.8)
	tween.tween_callback(p.node.queue_free)


@rpc("authority", "call_local", "reliable")
func _status_rpc(id: int, state: String) -> void:
	var s := _status_of(id)
	var p: Node3D = players.get(id)
	match state:
		WET:
			s.wet = true
			if p:
				sfx(SND_SPLASH, p, -6.0)
		DRY:
			s.wet = false
		SINGED:
			s.singed = true
			s.slow_until = Time.get_ticks_msec() + int(SINGE_SLOW_S * 1000.0)
			if p:
				_smoke(p, Vector3(0, 1.0, 0), 14)
				sfx(SND_CRACKLE, p, -2.0)
				p.rig.action("flinch", 1.0, 0.06, 0.35)
		BURNING:
			s.burning = true
			s.wet = false
			if p and p.alive:
				sfx(SND_IGNITE, p, -2.0)
				sfx(SND_SCREAM, p, -3.0)
				s.fx.sound = sfx_loop(SND_FIRE, p, -6.0, 1.15)
				p.rig.hands_up()  # flailing, until they drop
	_show_status(id)


@rpc("authority", "call_local", "reliable")
func _sudden_death_rpc() -> void:
	set_info("SUDDEN DEATH")
	sfx(SND_ALARM, null, -6.0)


# --- The room ----------------------------------------------------------------------------------

func build_arena() -> void:
	var d: Node = dressing
	var hx := ROOM.x / 2.0
	var hz := ROOM.y / 2.0
	# Floor: worn planks in the room, concrete outside it.
	solid_box(world, Vector3(ROOM.x + 1.0, 0.2, ROOM.y + 1.0), Vector3(0, -0.1, 0), d.surface("planks", Color(0.8, 0.75, 0.7)))
	d.slab(world, Vector3(34, 0.1, 26), Vector3(0, -0.15, -2.0), "concrete", Color(0.75, 0.72, 0.7))
	# Low brick walls all round (the camera looks over them), capped in steel, pipes along the sides.
	_wall(Vector3(ROOM.x + 1.0, WALL_H, 0.5), Vector3(0, WALL_H / 2.0, -hz - 0.25))
	_wall(Vector3(ROOM.x + 1.0, WALL_H * 0.5, 0.5), Vector3(0, WALL_H * 0.25, hz + 0.25))
	_wall(Vector3(0.5, WALL_H, ROOM.y), Vector3(-hx - 0.25, WALL_H / 2.0, 0))
	_wall(Vector3(0.5, WALL_H, ROOM.y), Vector3(hx + 0.25, WALL_H / 2.0, 0))
	for side in [-1.0, 1.0]:
		d.pipe(world, Vector3(side * (hx + 0.4), WALL_H + 0.07, -hz - 0.4), Vector3(side * (hx + 0.4), WALL_H + 0.07, hz + 0.4), 0.06)
	# Behind the bar the back wall goes up, with a backlit back bar and neon either side
	# (not over it: the top of the screen is the HUD's).
	d.slab(world, Vector3(ROOM.x + 1.0, 1.4, 0.5), Vector3(0, WALL_H + 0.7, -hz - 0.25), "brick")
	d.slab(world, Vector3(ROOM.x + 1.0, 1.6, 0.5), Vector3(0, WALL_H + 2.2, -hz - 0.25), "plaster")
	d.pipe(world, Vector3(-hx - 0.5, 3.05, -hz + 0.05), Vector3(hx + 0.5, 3.05, -hz + 0.05), 0.07)
	d.back_bar(world, 7.6, Vector3(0, 0, -hz + 0.2), 2.6, 7, false)
	d.neon(world, "Malört", Vector3(-hx + 1.6, 2.2, -hz + 0.03), Color(1.0, 0.2, 0.32), 0.36)
	d.neon(world, "FIREWATER", Vector3(hx - 1.8, 2.25, -hz + 0.03), Color(1.0, 0.55, 0.1), 0.22)
	d.game_prop("door", world, Vector3(hx - 0.6, 0, -hz + 0.02), 2.0)
	# The bar along the back wall, a few bottles left on it.
	blocker(world, Vector3(7.0, 1.05, 0.7), Vector3(0, 0.525, -hz + 0.65))
	d.counter(world, Vector3(7.0, 1.05, 0.7), Vector3(0, 0, -hz + 0.65))
	var rng := RandomNumberGenerator.new()
	rng.seed = 3  # the same on every peer
	for x in [-3.1, -2.95, -1.2, 0.4, 0.52, 2.3, 3.0]:
		props.liquor_bottle(world, rng.randi_range(0, 5)).position = Vector3(x, 1.05, -hz + 0.62 + rng.randf_range(-0.1, 0.1))
	# Tables to dodge round (cover from throws), a lamp over each.
	for at in TABLES:
		_table(at)
	_clutter(hx, hz)
	_fire_node = Node3D.new()
	_fire_node.name = "Fire"
	add_child(_fire_node)
	_items_node = Node3D.new()
	_items_node.name = "Items"
	add_child(_items_node)
	_lights()
	add_camera(Vector3(0, 10.5, 8.2), Vector3(0, 0, 0.5), 50.0)
	set_info("LAST ONE STANDING")


func spawn_points(count: int) -> Array:
	var corners := [Vector3(-5.2, 0, -2.4), Vector3(5.2, 0, 3.4), Vector3(5.2, 0, -2.4), Vector3(-5.2, 0, 3.4),
		Vector3(0, 0, 3.6)]
	return corners.slice(0, maxi(count, 1))


func _wall(size: Vector3, pos: Vector3) -> void:
	blocker(world, size, pos)
	dressing.slab(world, size, pos, "brick")
	dressing.slab(world, Vector3(size.x + 0.02, 0.05, size.z + 0.02), pos + Vector3(0, size.y / 2.0 + 0.025, 0), "dark_steel")


## A square pub table (the collision is the same box as ever), two stools tucked under it, a lamp over it.
func _table(at: Vector3) -> void:
	blocker(world, Vector3(1.1, 0.75, 1.1), at + Vector3(0, 0.375, 0))
	dressing.slab(world, Vector3(1.2, 0.05, 1.2), at + Vector3(0, 0.75, 0), "dark_planks")
	dressing.slab(world, Vector3(1.0, 0.1, 1.0), at + Vector3(0, 0.67, 0), "dark_steel")
	for corner in [Vector3(-0.45, 0, -0.45), Vector3(0.45, 0, -0.45), Vector3(-0.45, 0, 0.45), Vector3(0.45, 0, 0.45)]:
		dressing.slab(world, Vector3(0.06, 0.72, 0.06), at + corner + Vector3(0, 0.36, 0), "dark_steel")
	dressing.stool(world, at + Vector3(-0.42, 0, 0.5), 0.62)
	dressing.stool(world, at + Vector3(0.5, 0, -0.38), 0.62)
	dressing.pendant_lamp(world, at + Vector3(0, 4.0, 0), 2.1, 1.2, 3.5)


## Storage clutter outside the walls, where the camera sees past them.
func _clutter(hx: float, hz: float) -> void:
	var d: Node = dressing
	var w := hx + 0.9  # just outside a side wall
	d.game_prop("shelf", world, Vector3(-w - 0.3, 0, -2.6), 2.2, 90.0)
	d.game_prop("box", world, Vector3(-w - 0.2, 0, -0.6), 0.5, 20.0)
	d.game_prop("box", world, Vector3(-w - 0.25, 0.5, -0.55), 0.4, -15.0)
	d.game_prop("crate", world, Vector3(-w - 0.4, 0, 1.4), 0.7, 8.0)
	d.game_prop("pallet", world, Vector3(-w - 1.4, 0, 3.0), 1.6, 90.0)
	d.game_prop("boiler", world, Vector3(-w - 1.6, 0, -1.0), 2.6)
	d.keg(world, Vector3(w + 0.25, 0, -2.8))
	d.keg(world, Vector3(w + 0.7, 0, -2.5))
	d.keg(world, Vector3(w + 0.45, 0.63, -2.65))
	d.keg(world, Vector3(w + 0.2, 0, -1.6), true)
	d.game_prop("crate", world, Vector3(w + 0.4, 0, 0.6), 0.7, -10.0)
	d.game_prop("crate", world, Vector3(w + 0.5, 0.7, 0.65), 0.6, 25.0)
	d.game_prop("trolley", world, Vector3(w + 1.4, 0, 2.6), 1.0, 75.0)
	d.game_prop("cabinet", world, Vector3(w + 1.7, 0, -0.6), 1.7, -90.0)
	d.game_prop("radiator", world, Vector3(-w + 0.05, 0, hz - 0.8), 0.7, 90.0)
	d.hazard(world, Vector3(ROOM.x + 1.6, 0.01, 0.25), Vector3(0, -0.095, hz + 0.75))


func _lights() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 25, 0)
	sun.light_energy = 0.8
	sun.light_color = Color(1.0, 0.85, 0.7)
	sun.shadow_enabled = true
	add_child(sun)
	for at in [Vector3(-3.5, 3.2, 0), Vector3(3.5, 3.2, 0), Vector3(0, 3.2, 2.5)]:
		var lamp := OmniLight3D.new()
		lamp.position = at
		lamp.omni_range = 9.0
		lamp.light_energy = 3.0
		lamp.light_color = Color(1.0, 0.78, 0.5)
		add_child(lamp)
