extends RefCounted
## Test bot for Firewater-style arena games, shared by the minigame and online test harnesses:
## walks to the nearest loose item, carries it to within throwing range of its victim, faces them
## and throws, again and again. It side-steps when it bumps into a table and keeps out of fire.
## Each frame: mg.debug_inputs[bot.id] = bot.think(mg, delta)

const THROW_RANGE := 3.5
const KEEP_DISTANCE := 2.0
const AIM_TOLERANCE := 0.15  # radians

var id: int
var victim: int

var _last_pos := Vector3.INF
var _stuck_for: float = 0.0
var _detour := Vector2.ZERO
var _detour_left: float = 0.0
var _pressed: bool = false


func _init(player_id: int, victim_id: int) -> void:
	id = player_id
	victim = victim_id


func think(mg: Node, delta: float) -> Dictionary:
	var me: Node3D = mg.players.get(id)
	if me == null or not mg.is_alive(id):
		return {"move": Vector2.ZERO}
	var target := Vector3.INF
	var throw := false
	var stop := 0.05
	if mg.held.has(id):
		var them: Node3D = mg.players.get(victim)
		if them == null or not mg.is_alive(victim):
			return {"move": Vector2.ZERO}
		target = them.position
		var to_them := target - me.position
		throw = to_them.length() < THROW_RANGE \
			and absf(angle_difference(me.net_facing, atan2(to_them.x, to_them.z))) < AIM_TOLERANCE
		stop = KEEP_DISTANCE
	else:
		for item in mg.items.values():
			if item.holder == mg.NOBODY and item.flight == null and not item.falling and not _in_fire(mg, item.node.position, 0.2) and (target == Vector3.INF
					or me.position.distance_to(item.node.position) < me.position.distance_to(target)):
				target = item.node.position
	var move := Vector2.ZERO
	if target != Vector3.INF:
		var d := Vector2(target.x - me.position.x, target.z - me.position.z)
		# Inside the stop distance keep turning toward the target slowly, so the bot faces it.
		move = d.normalized() if d.length() > stop else d.normalized() * 0.2
	move = _avoid_fire(mg, me, move)
	move = _unstick(me, move, delta)
	var press := throw and not _pressed  # a fresh press each time (throws are edge-triggered)
	_pressed = press
	return {"move": move, "action": press}


## Don't step into a burning puddle: turn aside (whichever way is clear) or stop.
func _avoid_fire(mg: Node, me: Node3D, move: Vector2) -> Vector2:
	if move.length() < 0.01:
		return move
	for turn in [0.0, PI / 2.0, -PI / 2.0, PI]:
		var m := move.rotated(turn)
		if not _in_fire(mg, me.position + Vector3(m.x, 0.0, m.y).normalized() * 0.6, 0.3):
			return m
	return Vector2.ZERO


func _in_fire(mg: Node, at: Vector3, margin: float) -> bool:
	for p in mg.puddles.values():
		if p.fire and Vector2(at.x - p.pos.x, at.z - p.pos.z).length() < p.radius + margin:
			return true
	return false


## When trying to run but not moving (a table in the way), side-step for a moment.
func _unstick(me: Node3D, move: Vector2, delta: float) -> Vector2:
	var moved := INF if _last_pos == Vector3.INF else me.position.distance_to(_last_pos)
	_last_pos = me.position
	if _detour_left > 0.0:
		_detour_left -= delta
		return _detour
	if move.length() > 0.5 and moved < delta * 1.0:
		_stuck_for += delta
		if _stuck_for > 0.25:
			_stuck_for = 0.0
			_detour = Vector2(-move.y, move.x) * (1.0 if randf() < 0.5 else -1.0)
			_detour_left = 0.6
			return _detour
	else:
		_stuck_for = 0.0
	return move
