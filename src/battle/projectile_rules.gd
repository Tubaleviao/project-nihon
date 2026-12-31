extends RefCounted
## Phase 343 — the pure half of an arrow's flight. Positions are offsets (metres) from wherever the arrow left, so
## the arithmetic stays precise at any distance from the world origin.

## Spacing of the ground samples along a step (the voxel tile is 0.5 m).
const GROUND_STEP_M := 0.2

## Where an arrow that left `origin` at `velocity` is after `t` seconds under `gravity` (m/s², downward).
static func position_at(origin: Vector3, velocity: Vector3, gravity: float, t: float) -> Vector3:
	return origin + velocity * t + Vector3.DOWN * (0.5 * gravity * t * t)

## The share (0..1) of the segment `from` -> `to` at which it meets the upright capsule of a body whose feet are at
## `feet`, `radius` thick and `height` tall; -1.0 when it passes by.
static func capsule_hit(from: Vector3, to: Vector3, feet: Vector3, radius: float, height: float) -> float:
	var low := feet + Vector3.UP * minf(radius, height * 0.5)
	var high := feet + Vector3.UP * maxf(height - radius, height * 0.5)
	var pts := Geometry3D.get_closest_points_between_segments(from, to, low, high)
	if pts[0].distance_to(pts[1]) > radius:
		return -1.0
	var length := from.distance_to(to)
	if length <= 0.0:
		return 0.0
	# Back from the nearest point to where the segment enters the body.
	var gap := pts[0].distance_to(pts[1])
	var back := sqrt(maxf(radius * radius - gap * gap, 0.0))
	return clampf((from.distance_to(pts[0]) - back) / length, 0.0, 1.0)

## The share of the segment at which it first enters solid ground (`solid(point) -> bool`); -1.0 when it is clear.
static func ground_hit(from: Vector3, to: Vector3, solid: Callable) -> float:
	var length := from.distance_to(to)
	var steps := maxi(1, ceili(length / GROUND_STEP_M))
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		if bool(solid.call(from.lerp(to, t))):
			return t
	return -1.0

## What the segment meets first: { kind: "creature" | "ground" | "", id, at }. `bodies` is
## [{ id, feet, radius, height }]; `solid` as in `ground_hit` (invalid: no ground).
static func first_hit(from: Vector3, to: Vector3, bodies: Array, solid: Callable) -> Dictionary:
	var best := { "kind": "", "id": "", "at": 2.0 }
	for body: Dictionary in bodies:
		var at := capsule_hit(from, to, body["feet"], float(body["radius"]), float(body["height"]))
		if at >= 0.0 and at < float(best["at"]):
			best = { "kind": "creature", "id": str(body["id"]), "at": at }
	if solid.is_valid():
		var at := ground_hit(from, from.lerp(to, minf(float(best["at"]), 1.0)), solid)
		if at >= 0.0:
			return { "kind": "ground", "id": "", "at": at * minf(float(best["at"]), 1.0) }
	return best

## `direction` (a unit vector) turned by up to `degrees`; `r1` and `r2` are two rolls in 0..1.
static func spread(direction: Vector3, degrees: float, r1: float, r2: float) -> Vector3:
	var side := direction.cross(Vector3.UP if absf(direction.y) < 0.99 else Vector3.RIGHT).normalized()
	var axis := side.rotated(direction, r2 * TAU)
	return direction.rotated(axis, deg_to_rad(degrees) * sqrt(r1)).normalized()

## The cone (degrees) an arrow leaves in: `aim` is the fabric's Ranged.aim; `apprentice` is Archery at that tier.
static func spread_degrees(aim: Dictionary, apprentice: bool, wind_kmh: float) -> float:
	var degrees := float(aim.get("spreadDeg", 0.0))
	if apprentice:
		degrees *= 1.0 - float(aim.get("apprenticeBonus", 0.0))
	return degrees + maxf(wind_kmh - float(aim.get("windThresholdKmh", 0.0)), 0.0) * float(aim.get("windFactor", 0.0))
