extends RefCounted
## Phase 406 — the arithmetic behind `BodyLayer`: a damped spring, the fade of a pose offset, how far a body leans, and a
## two-bone leg. Pure (no scene, no clock), so the suite checks each one; the layer only applies the results to bones.

## A spring is stepped at most this far at a time, so a slow frame cannot make it explode.
const MAX_STEP := 1.0 / 60.0
const MAX_STEPS := 8

## Seconds the difference between the last pose and the next takes to fade when a clip is cut to (`BodyLayer.cut`).
const CUT_SECONDS := 0.16

## Radians of lean per m/s² of acceleration, and the most a body leans forwards, backwards or into a turn.
const LEAN_PER_ACCEL := 0.011
const MAX_LEAN := 0.17
## The most the head looks ahead into a turn, and radians of it per rad/s of turning.
const MAX_LOOK := 0.42
const LOOK_PER_RATE := 0.075


## One spring: a vector that is pushed (`kick`) or given somewhere to be (`target`), and comes to rest there.
class Spring:
	var value := Vector3.ZERO
	var speed := Vector3.ZERO
	var target := Vector3.ZERO
	## Swings per second when undamped, and the damping (1 comes to rest without passing the target).
	var pace: float
	var damping: float

	func _init(swings_per_second: float, damping_ratio: float) -> void:
		pace = swings_per_second
		damping = damping_ratio

	func kick(impulse: Vector3) -> void:
		speed += impulse

	func step(delta: float) -> Vector3:
		var steps := clampi(ceili(delta / MAX_STEP), 1, MAX_STEPS)
		var dt := minf(delta, MAX_STEP * MAX_STEPS) / float(steps)
		var w := TAU * pace
		for i in steps:
			speed += ((target - value) * w * w - speed * 2.0 * damping * w) * dt
			value += speed * dt
		if value.distance_squared_to(target) < 1e-8 and speed.length_squared() < 1e-6:
			value = target
			speed = Vector3.ZERO
		return value

	func at_rest() -> bool:
		return value == Vector3.ZERO and speed == Vector3.ZERO and target == Vector3.ZERO

	func clear() -> void:
		value = Vector3.ZERO
		speed = Vector3.ZERO
		target = Vector3.ZERO


## The share of a pose offset left `t` seconds into a fade of `seconds`: 1 to 0, starting and ending without a jerk.
static func fade(t: float, seconds: float) -> float:
	if seconds <= 0.0 or t >= seconds:
		return 0.0
	var u := clampf(t / seconds, 0.0, 1.0)
	return 1.0 - u * u * u * (u * (u * 6.0 - 15.0) + 10.0)


## The axis (its length the angle, radians) that tips an upright body towards the horizontal direction `dir`.
static func tip(dir: Vector3, angle: float) -> Vector3:
	var flat := Vector3(dir.x, 0.0, dir.z)
	return Vector3.ZERO if flat.length_squared() < 1e-8 else Vector3.UP.cross(flat.normalized()) * angle


## The lean of a body accelerating at `accel` (m/s², horizontal): into the acceleration, so forwards when it sets off,
## backwards when it brakes and inwards when it turns.
static func lean_for(accel: Vector3) -> Vector3:
	return tip(accel, minf(Vector2(accel.x, accel.z).length() * LEAN_PER_ACCEL, MAX_LEAN))


## Radians the head is ahead of the body in a turn of `yaw_rate` (rad/s).
static func look_for(yaw_rate: float) -> float:
	return clampf(yaw_rate * LOOK_PER_RATE, -MAX_LOOK, MAX_LOOK)


## A rotation vector (axis times angle) as a quaternion.
static func turn(v: Vector3) -> Quaternion:
	var angle := v.length()
	return Quaternion.IDENTITY if angle < 1e-6 else Quaternion(v / angle, angle)


## The rotations that move the end of a two-bone limb (`hip`, `knee`, `foot` as posed) to `target`, as [thigh, shin]
## turns in the same space: the thigh's applies to the whole leg, the shin's after it. The knee keeps the plane it is
## in (`pole` when the leg is straight); a target out of reach is reached for.
static func solve_leg(hip: Vector3, knee: Vector3, foot: Vector3, target: Vector3, pole: Vector3) -> Array:
	var a := hip.distance_to(knee)
	var b := knee.distance_to(foot)
	if a < 1e-5 or b < 1e-5 or hip.distance_to(target) < 1e-5:
		return [Quaternion.IDENTITY, Quaternion.IDENTITY]
	var reach := clampf(hip.distance_to(target), absf(a - b) + 1e-4, (a + b) * 0.9995)
	var aim := (target - hip).normalized()
	var bend := knee - hip
	bend -= aim * bend.dot(aim)
	if bend.length() < a * 0.02:
		bend = pole - aim * pole.dot(aim)
	if bend.length_squared() < 1e-10:
		return [Quaternion.IDENTITY, Quaternion.IDENTITY]
	var along := clampf((a * a + reach * reach - b * b) / (2.0 * reach), -a, a)
	var new_knee := hip + aim * along + bend.normalized() * sqrt(maxf(0.0, a * a - along * along))
	var thigh := Quaternion((knee - hip).normalized(), (new_knee - hip).normalized())
	var shin_now := (thigh * (foot - knee)).normalized()
	var shin := Quaternion(shin_now, (hip + aim * reach - new_knee).normalized())
	return [thigh, shin]
