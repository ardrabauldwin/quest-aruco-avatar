class_name NaretHeadScan
extends RefCounted
## Safety gate (team to-do, issue #1, 2. Sicherheit prüfen): "head movement to the left and
## to the right (surroundings scanned)". The view direction at the start of the step is the
## reference; the head has to turn at least TURN_RAD to each side of it, in any order.

## 35 -> 20 degrees (19 Nov 2026, headset: the left/right check missed natural head turns).
## 20 -> 30 degrees, held HOLD_S (4 Dec 2026, headset: "I said the scene is safe without
## looking left or right, and it was accepted"; the scan had completed from small
## movements while the instruction was still playing).
const TURN_RAD := deg_to_rad(30.0)
## A side counts once the head has stayed turned that far for this long.
const HOLD_S := 0.3

var left := false
var right := false
var _reference := NAN
var _held_left := 0.0
var _held_right := 0.0
## The widest turn to each side so far (degrees), for the log.
var widest_left := 0.0
var widest_right := 0.0

func reset() -> void:
	left = false
	right = false
	_reference = NAN
	_held_left = 0.0
	_held_right = 0.0
	widest_left = 0.0
	widest_right = 0.0

func done() -> bool:
	return left and right

## forward: the headset's view direction (world); delta: seconds since the last call
## (the default lets a single sample stand for a held turn). Returns true when this call
## completed the scan.
func update(forward: Vector3, delta: float = HOLD_S) -> bool:
	var flat := Vector2(forward.x, forward.z)
	if flat.length_squared() < 0.0001: return false
	var yaw := atan2(-flat.x, -flat.y) # 0 = looking along -Z; positive = turned left
	if is_nan(_reference):
		_reference = yaw
		return false
	var was := done()
	var turn := wrapf(yaw - _reference, -PI, PI)
	widest_left = maxf(widest_left, rad_to_deg(turn))
	widest_right = maxf(widest_right, -rad_to_deg(turn))
	_held_left = _held_left + delta if turn > TURN_RAD else 0.0
	_held_right = _held_right + delta if turn < -TURN_RAD else 0.0
	if _held_left >= HOLD_S: left = true
	if _held_right >= HOLD_S: right = true
	return done() and not was
