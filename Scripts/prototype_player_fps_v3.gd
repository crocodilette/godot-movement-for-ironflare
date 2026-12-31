extends CharacterBody3D
## Single-player FPS controller. Units are metres, seconds and degrees.
## Jump toward an edge with forward held. Forward catches and climbs walls. Release forward to slip.
## Release forward on a ledge grab to hang. Forward pulls up, crouch/back drops, jump bounces.
## Jump then crouch near the end of the pull for a superglide. Turn and scroll
## up during a jump to redirect momentum. Wheel down requests a buffered jump.
## Required: Head/HeadCamera, CollisionShape3D with an upright CapsuleShape3D.
## Input Map: forward, backward, strafe_left, strafe_right, crouch, jump.
## Optional: sprint (walk modifier), esc_back. Leave wheel bindings out of Input Map.
## F3 toggles movement telemetry. Escape releases mouse, left click recaptures.

enum Mode { GROUND, AIR, SLIDE, CLIMB, WALL_SLIP, HANG, MANTLE }

@export_group("Movement")
@export var mouse_sensitivity := 0.1
@export var normal_speed := 7.0
@export var slow_speed := 4.6
@export var jump_velocity := 5.3
@export var bhop_mode := true
@export var ground_acceleration := 14.0
@export var ground_friction := 6.0
@export var air_accel := 12.0
@export var air_cap := 0.85
@export var jump_buffer := 0.105
## First part of recovery stays at minimum height. Velocity scales with sqrt(height).
@export_range(0.0, 1.0) var minimum_jump_height_ratio := 0.31
@export var fatigue_hold := 0.15
@export var fatigue_recovery := 0.80
@export_group("Crouch and slide")
@export_range(0.5, 0.95) var crouch_ratio := 0.667
@export var crouch_speed := 2.6
@export var slide_threshold := 0.90  # Fraction of normal speed
@export_range(0.1, 1.0) var landing_slide_threshold := 0.46
## Fraction of takeoff speed carried through an airborne directional reversal.
@export_range(0.0, 1.0) var turn_carry := 0.72
## Extra speed once per crouch press. A landing can continue an existing slide.
@export var slide_boost := 1.7
## Ceiling for ordinary input-driven gains, including repeated slide jumps.
## A faster launch or downhill speed is retained. Zero uses sprint + slide boost.
@export_range(0, 40, 0.1) var movement_speed_limit := 0.0
@export var slide_cooldown := 1.15
@export var slide_drag := 0.68
@export var air_tuck := true
@export_group("Lurch and wheel")
@export var wheel_up_forward := true
@export var wheel_down_jump := true
@export_range(0.1, 5.0) var scroll_sensitivity := 1.0
@export_range(1, 16) var max_wheel_steps := 5
@export var lurch_window := 0.4
## Maximum turn per press early in a jump. Wheel and keys share the same limit.
@export_range(0, 45, 0.5) var lurch_degrees := 7.0
## Maximum stored turn for a cluster of presses, replenished over physics time.
@export_range(0, 90, 1) var lurch_burst_degrees := 14.0
@export_range(0, 1440, 10) var lurch_degrees_per_second := 420.0
@export_group("Traversal")
## Zero uses the player's collision mask. Include solid geometry only.
@export_flags_3d_physics var traversal_mask := 0
@export var wall_reach := 0.21
@export var wall_slip_speed := 1.45
@export var wall_slip_acceleration := 4.0
@export var wall_cling_time := 0.14
@export var wall_catch_max_fall := 12.0
@export var climb_speed := 3.65
@export var climb_duration := 0.63
@export var mantle_duration := 0.32
@export var hang_duration := 1.2
## Reject bounce inputs from the ground jump burst while still allowing grabs.
@export_range(0, 0.35, 0.005) var wall_jump_lockout := 0.14
@export var wall_jump_speed := 6.5
@export var wall_jump_up := 5.0
@export var superglide_window := 0.065
@export var superglide_pair_time := 0.045
@export var superglide_speed := 12.4
@export var superglide_up := 3.4
@export_group("View")
@export var fov_boost := 10.0
@export var view_response := 14.0
@export var show_debug := false

@onready var head_group: Node3D = $Head
@onready var camera: Camera3D = $Head/HeadCamera
@onready var environment_collision: CollisionShape3D = $CollisionShape3D
@onready var speedometer := get_node_or_null("UserInterface/Speedometer") as Label
@onready var jump_timecount := get_node_or_null("UserInterface/JumpTime") as Label
@onready var jump_timer := get_node_or_null("JumpTimer") as Timer

var mode := Mode.AIR
var is_currently_crouching := false
var wished_direction := Vector3.ZERO
var capsule: CapsuleShape3D
var standing_height: float
var crouched_height: float
var feet_offset_y: float
var standing_head_y: float
var base_fov: float
var debug_label: Label
var physics_time := 0.0
var jump_pressed_at := -10.0
var crouch_pressed_at := -10.0
var jump_real_seconds := -10.0
var press_serial := 0
var jump_order := 0
var crouch_order := 0
var crouch_real_seconds := -10.0
var next_slide := 0.0
var next_wall := 0.0
var lurch_end := -10.0
var glide_end := -10.0
var wall_normal := Vector3.ZERO
var blocked_wall_normal := Vector3.ZERO
var wall_start := 0.0
var mantle_destination := Vector3.ZERO
var mantle_origin := Vector3.ZERO
var mantle_elapsed := 0.0
var mantle_entry_speed := 0.0
var wheel_fraction := Vector2.ZERO
var pending_directions: Array[Vector3] = []
var wheel_count := 0
var lurch_count := 0
var tuck_offset := 0.0
var block_auto_jump := false
var fatigue_start := -100.0
var flight_time := 0.0
var takeoff_speed := 0.0
var climb_elapsed := 0.0
var slip_start := 0.0
var wall_jump_allowed_at := -10.0
var boosted_crouch_order := 0
var remaining_turn_degrees := 0.0
var last_event := "-"
var facing := Vector3.FORWARD


func _enter_tree() -> void:
	if str(name).is_valid_int() and str(name).to_int() > 0:
		set_multiplayer_authority(str(name).to_int())


# Duplicate the capsule so changing stance cannot resize another player.
func _ready() -> void:
	if (
		not environment_collision
		or not head_group
		or not camera
		or not environment_collision.shape is CapsuleShape3D
	):
		push_error(
			"Player needs Head/HeadCamera and an upright CapsuleShape3D on CollisionShape3D."
		)
		set_process(false)
		set_physics_process(false)
		set_process_input(false)
		return
	capsule = environment_collision.shape.duplicate() as CapsuleShape3D
	environment_collision.shape = capsule
	standing_height = capsule.height
	crouched_height = maxf(standing_height * crouch_ratio, 2.0 * capsule.radius)
	feet_offset_y = environment_collision.position.y - standing_height * 0.5
	standing_head_y = head_group.position.y
	base_fov = camera.fov
	camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if jump_timer:
		jump_timer.one_shot = true
		jump_timer.stop()
	var hud := CanvasLayer.new()
	hud.layer = 20
	add_child(hud)
	debug_label = Label.new()
	debug_label.position = Vector2(14, 100)
	debug_label.visible = show_debug
	hud.add_child(debug_label)


# Record discrete presses in arrival order. Each tap keeps its yaw at input time.
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F3:
			show_debug = not show_debug
		if (
			event.keycode == KEY_ESCAPE
			or (InputMap.has_action("esc_back") and event.is_action_pressed("esc_back"))
		):
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			pending_directions.clear()
			jump_pressed_at = -10.0
			return
	if not _controls_active():
		if (
			event is InputEventMouseButton
			and event.pressed
			and event.button_index == MOUSE_BUTTON_LEFT
		):
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if event is InputEventMouseMotion:
		rotate_y(deg_to_rad(-event.screen_relative.x * mouse_sensitivity))
		head_group.rotation.x = clampf(
			head_group.rotation.x - deg_to_rad(event.screen_relative.y * mouse_sensitivity),
			-1.55,
			1.55
		)
		return
	if event is InputEventMouseButton and event.pressed:
		var wheel_delta := (absf(event.factor) if event.factor != 0.0 else 1.0) * scroll_sensitivity
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and wheel_up_forward:
			wheel_fraction.x += wheel_delta
			var count := mini(floori(wheel_fraction.x), maxi(0, max_wheel_steps - wheel_count))
			wheel_fraction.x = fposmod(wheel_fraction.x, 1.0)
			for _index in count:
				_tap(Vector3.FORWARD)
			wheel_count += count
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and wheel_down_jump:
			wheel_fraction.y += wheel_delta
			if wheel_fraction.y >= 1.0:
				wheel_fraction.y = fposmod(wheel_fraction.y, 1.0)
				_request_jump()
			return
	if event.is_action_pressed("jump"):
		_request_jump()
	if event.is_action_pressed("crouch"):
		crouch_pressed_at = physics_time
		press_serial += 1
		crouch_order = press_serial
		crouch_real_seconds = Time.get_ticks_usec() * 0.000001
	if event.is_action_pressed("forward"):
		_tap(Vector3.FORWARD)
	if event.is_action_pressed("backward"):
		_tap(Vector3.BACK)
	if event.is_action_pressed("strafe_left"):
		_tap(Vector3.LEFT)
	if event.is_action_pressed("strafe_right"):
		_tap(Vector3.RIGHT)


func _request_jump() -> void:
	jump_pressed_at = physics_time
	press_serial += 1
	jump_order = press_serial
	jump_real_seconds = Time.get_ticks_usec() * 0.000001


func _tap(local_direction: Vector3) -> void:
	if pending_directions.size() < 24:
		pending_directions.append((global_basis * local_direction).slide(Vector3.UP).normalized())


func _horizontal_velocity() -> Vector3:
	return Vector3(velocity.x, 0, velocity.z)


func _set_horizontal_velocity(horizontal: Vector3) -> void:
	velocity.x = horizontal.x
	velocity.z = horizontal.z


# Resolve one movement mode per tick. Mantling performs its own swept motion.
func _physics_process(delta: float) -> void:
	physics_time += delta
	var controls_enabled := _controls_active()
	var move_input := (
		Input.get_vector("strafe_left", "strafe_right", "forward", "backward")
		if controls_enabled
		else Vector2.ZERO
	)
	facing = (-global_basis.z).slide(Vector3.UP).normalized()
	wished_direction = (
		(global_basis * Vector3(move_input.x, 0, move_input.y)).slide(Vector3.UP).normalized()
	)
	var crouch_held := controls_enabled and Input.is_action_pressed("crouch")
	var jump_held := controls_enabled and Input.is_action_pressed("jump")
	if not jump_held:
		block_auto_jump = false
	var forward := move_input.y < -0.1
	var grounded := is_on_floor()
	var jump_buffered := physics_time - jump_pressed_at <= jump_buffer
	# Compare the time the press arrived, not when it gets consumed. An early
	# wheel notch must never become a valid bounce by waiting in the buffer.
	var bounce_requested := jump_buffered and jump_pressed_at >= wall_jump_allowed_at
	if mode == Mode.MANTLE:
		_pull(delta)
	elif mode in [Mode.CLIMB, Mode.WALL_SLIP, Mode.HANG] and not grounded:
		flight_time += delta
		_wall_move(delta, forward, bounce_requested, crouch_held)
	else:
		var landed := grounded and flight_time >= 0.06
		if grounded:
			if landed:
				fatigue_start = physics_time
				if jump_timer:
					jump_timer.start(maxf(0.001, fatigue_recovery))
			flight_time = 0.0
			blocked_wall_normal = Vector3.ZERO
			# Rebase on landing without moving the collider or camera in world space.
			if tuck_offset > 0.0:
				global_position.y += tuck_offset
				environment_collision.position.y -= tuck_offset
				head_group.position.y -= tuck_offset
				tuck_offset = 0.0
			lurch_end = -1.0
		_stance(crouch_held, grounded)
		if grounded:
			# Holding jump through touchdown should not eat a requested slide.
			# A new buffered jump still permits an immediate slide jump.
			if landed and crouch_held and jump_held:
				block_auto_jump = true
			_ground(
				delta,
				jump_buffered or (bhop_mode and jump_held and not block_auto_jump),
				controls_enabled,
				landed
			)
		else:
			flight_time += delta
			if is_on_wall():
				takeoff_speed = 0.0
			mode = Mode.AIR
			if not _try_wall(forward, bounce_requested, crouch_held):
				velocity += get_gravity() * delta
				_accelerate(wished_direction, air_cap, air_accel * normal_speed * delta)
			if mode == Mode.AIR:
				_lurch(delta)
		if mode != Mode.MANTLE:
			move_and_slide()
	pending_directions.clear()
	wheel_count = 0


func _speed_limit() -> float:
	return (
		maxf(normal_speed, movement_speed_limit)
		if movement_speed_limit > 0.0
		else normal_speed + slide_boost
	)


# Projected speed controls acceleration along the desired axis. A separate
# horizontal limit prevents repeated sideways acceleration from stacking speed.
func _accelerate(direction: Vector3, cap: float, amount: float) -> void:
	var room := cap - _horizontal_velocity().dot(direction)
	if room > 0:
		var horizontal := _horizontal_velocity()
		var allowed_speed := maxf(_speed_limit(), horizontal.length())
		var accelerated := horizontal + direction * minf(amount, room)
		_set_horizontal_velocity(accelerated.limit_length(allowed_speed))


# Recover jump height after landing. Launch velocity scales with the square root of height.
func _jump_scale() -> float:
	var age := physics_time - fatigue_start
	var recovery := clampf(
		(age - fatigue_hold) / maxf(0.001, fatigue_recovery - fatigue_hold), 0, 1
	)
	return sqrt(lerpf(minimum_jump_height_ratio, 1.0, recovery))


# Handle slide entry before jumping so a buffered jump can inherit the initial boost.
func _ground(delta: float, jump: bool, controls_enabled: bool, landed: bool) -> void:
	var speed := _horizontal_velocity().length()
	var threshold := normal_speed * (landing_slide_threshold if landed else slide_threshold)
	# Opposing air acceleration can erase most of the old axis during an A-W-D turn.
	# Carry speed only on an intentional crouch landing, never through an impact.
	if landed and is_currently_crouching and not is_on_wall() and takeoff_speed >= threshold:
		var carry := minf(takeoff_speed, normal_speed) * turn_carry
		if speed < threshold and wished_direction != Vector3.ZERO and carry >= threshold:
			_set_horizontal_velocity(wished_direction * carry)
			speed = carry
	takeoff_speed = 0.0
	var sliding := (
		mode == Mode.SLIDE
		and is_currently_crouching
		and speed > minf(3.0, normal_speed * landing_slide_threshold * 0.8)
	)
	if not sliding and is_currently_crouching and speed >= threshold:
		sliding = true
		# Consume this press even during cooldown. Holding crouch across several
		# touchdowns must not turn one press into a new boost every cooldown.
		if crouch_order != boosted_crouch_order:
			boosted_crouch_order = crouch_order
			if physics_time >= next_slide and (landed or physics_time - crouch_pressed_at < 0.32):
				var boost_room := maxf(0.0, _speed_limit() - speed)
				velocity += _horizontal_velocity().normalized() * minf(slide_boost, boost_room)
				next_slide = physics_time + slide_cooldown
	mode = Mode.SLIDE if sliding else Mode.GROUND
	if jump:
		wall_jump_allowed_at = physics_time + wall_jump_lockout
		takeoff_speed = _horizontal_velocity().length()
		_launch(jump_velocity * _jump_scale(), "slide jump" if sliding else "jump")
		return
	if sliding:
		var downhill := get_gravity().slide(get_floor_normal())
		_set_horizontal_velocity(
			_horizontal_velocity() * exp(-slide_drag * delta) + downhill * delta
		)
		_accelerate(wished_direction, 2.0, 3.0 * delta)
		return
	var walk := (
		controls_enabled and InputMap.has_action("sprint") and Input.is_action_pressed("sprint")
	)
	var target := crouch_speed if is_currently_crouching else (slow_speed if walk else normal_speed)
	_set_horizontal_velocity(
		(
			_horizontal_velocity().normalized()
			* maxf(0.0, speed - maxf(speed, 2.0) * ground_friction * delta)
		)
	)
	_accelerate(wished_direction, target, target * ground_acceleration * delta)


func _launch(up: float, label: String) -> void:
	mode = Mode.AIR
	velocity.y = up
	jump_pressed_at = -10.0
	lurch_end = physics_time + lurch_window
	lurch_count = 0
	remaining_turn_degrees = lurch_burst_degrees
	last_event = label


# Spend only the angle actually turned. Refill in seconds so a high-resolution
# mouse cannot multiply steering by delivering several events in one tick.
func _lurch(delta: float) -> void:
	if physics_time >= lurch_end:
		return
	remaining_turn_degrees = minf(
		lurch_burst_degrees, remaining_turn_degrees + lurch_degrees_per_second * delta
	)
	var strength := clampf((lurch_end - physics_time) / maxf(lurch_window * 0.65, 0.001), 0, 1)
	for tap_direction in pending_directions:
		var horizontal := _horizontal_velocity()
		if horizontal.length() < 0.1:
			return
		var max_turn := deg_to_rad(minf(lurch_degrees * strength, remaining_turn_degrees))
		var desired_turn := horizontal.signed_angle_to(tap_direction, Vector3.UP)
		var applied_turn := clampf(desired_turn, -max_turn, max_turn)
		# Rotation alone can accumulate tiny rounding errors over repeated hops.
		_set_horizontal_velocity(
			horizontal.rotated(Vector3.UP, applied_turn).limit_length(horizontal.length())
		)
		remaining_turn_degrees = maxf(0.0, remaining_turn_degrees - absf(rad_to_deg(applied_turn)))
		lurch_count += 1


# Geometry queries use world space. Keep the player's original foot offset.
func _mask() -> int:
	return traversal_mask if traversal_mask else collision_mask


func _clear(at: Vector3, height: float) -> bool:
	var shape := CapsuleShape3D.new()
	shape.radius = capsule.radius - 0.003
	shape.height = height - 0.006
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis.IDENTITY, at + Vector3.UP * (feet_offset_y + height * 0.5))
	query.collision_mask = _mask()
	query.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


# Keep feet planted on the floor. In air, raise the feet and preserve head height.
func _stance(crouch_held: bool, grounded: bool) -> void:
	if crouch_held == is_currently_crouching:
		return
	var change := standing_height - crouched_height
	if crouch_held:
		if air_tuck and not grounded and flight_time > 0.025:
			tuck_offset = change
	else:
		# Extend down first in air. A ledge beneath the tucked feet blocks release.
		if not _clear(global_position, standing_height):
			return
		tuck_offset = 0.0
	capsule.height = crouched_height if crouch_held else standing_height
	environment_collision.position.y = feet_offset_y + tuck_offset + capsule.height * 0.5
	is_currently_crouching = crouch_held


func _ray(a: Vector3, b: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(a, b, _mask(), [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(query)


# Probe multiple heights so a low ledge can still be caught below chest level.
func _wall(direction: Vector3) -> Dictionary:
	var feet := global_position + Vector3.UP * feet_offset_y
	for fraction in [0.32, 0.66, 0.09]:
		var origin: Vector3 = feet + Vector3.UP * (capsule.height * float(fraction))
		var hit := _ray(origin, origin + direction * (capsule.radius + wall_reach))
		if hit and absf(hit.normal.y) < 0.24:
			return hit
	return {}


# Check the landing volume and both legs of the up-then-forward mantle path.
func _ledge(hit: Dictionary) -> bool:
	var feet := global_position + Vector3.UP * feet_offset_y
	var p: Vector3 = hit.position
	var inward := -wall_normal
	var top := Vector3(p.x, feet.y + standing_height + 0.15, p.z) + inward * (capsule.radius + 0.08)
	var surface := _ray(top, Vector3(top.x, feet.y + 0.05, top.z))
	if not surface or surface.normal.y < cos(floor_max_angle):
		return false
	var destination: Vector3 = surface.position + Vector3.UP * (0.018 - feet_offset_y)
	if not _clear(destination, standing_height):
		return false
	# Sweep up first, then across, so a ceiling or overhang rejects the route.
	var lift := Vector3.UP * (destination.y - global_position.y)
	var apex := global_transform.translated(lift)
	if test_move(global_transform, lift) or test_move(apex, destination - apex.origin):
		return false
	mantle_destination = destination
	return true


# A jump lockout suppresses only the bounce. Forward can still catch a wall immediately.
func _try_wall(forward: bool, jump_buffered: bool, crouch_held: bool) -> bool:
	if physics_time < next_wall or crouch_held or is_currently_crouching:
		return false
	if not (jump_buffered or forward):
		return false
	var direction := _horizontal_velocity().normalized()
	if direction == Vector3.ZERO or direction.dot(facing) > 0.7:
		direction = facing
	var hit := _wall(direction)
	if not hit and direction != facing:
		hit = _wall(facing)
	if not hit and jump_buffered and is_on_wall():
		hit = _wall(-get_wall_normal().slide(Vector3.UP).normalized())
	if not hit:
		return false
	var normal: Vector3 = hit.normal
	wall_normal = normal.slide(Vector3.UP).normalized()
	if blocked_wall_normal.dot(wall_normal) > 0.94:
		return false
	if jump_buffered:
		_bounce()
		return true
	if not forward or wished_direction.dot(-wall_normal) < 0.64 or facing.dot(-wall_normal) < 0.5:
		return false
	if velocity.y < -wall_catch_max_fall:
		return false
	# Close the probe gap with a swept move before attaching.
	var gap := (global_position - (hit.position as Vector3)).dot(wall_normal) - capsule.radius
	if gap > 0.003:
		move_and_collide(-wall_normal * (gap - 0.003))
	takeoff_speed = 0.0
	climb_elapsed = 0.0
	mantle_entry_speed = _horizontal_velocity().length()
	wall_start = physics_time
	if _ledge(hit):
		_begin_hang()
		return true
	mode = Mode.CLIMB
	last_event = "wall catch"
	velocity = Vector3.UP * climb_speed
	return true


func _begin_hang() -> void:
	mode = Mode.HANG
	wall_start = physics_time
	velocity = Vector3.ZERO
	jump_pressed_at = -10.0
	last_event = "grab"


func _drop() -> void:
	blocked_wall_normal = wall_normal
	mode = Mode.AIR
	next_wall = physics_time + 0.22
	velocity = Vector3.DOWN * 0.4


func _bounce() -> void:
	takeoff_speed = 0.0
	var tangent := _horizontal_velocity().slide(wall_normal)
	velocity = tangent + wall_normal * wall_jump_speed
	blocked_wall_normal = wall_normal
	next_wall = physics_time + 0.2
	_launch(wall_jump_up, "wall jump")


# Keep the same climb allowance across slip and climb transitions.
func _wall_move(delta: float, forward: bool, jump_buffered: bool, crouch_held: bool) -> void:
	var elapsed := physics_time - wall_start
	if jump_buffered:
		_bounce()
	elif crouch_held or wished_direction.dot(wall_normal) > 0.25:
		_drop()
	elif mode == Mode.HANG:
		if forward and elapsed >= 0.055:
			mode = Mode.MANTLE
			mantle_origin = global_position
			mantle_elapsed = 0.0
			jump_pressed_at = -10.0
			crouch_pressed_at = -10.0
			last_event = "mantle"
			return
		if elapsed >= hang_duration:
			_drop()
	else:
		var hit := _wall(-wall_normal)
		var pushing := forward and wished_direction.dot(-wall_normal) > 0.45
		if not hit or wall_normal.dot(hit.normal) < 0.8:
			_drop()
		elif pushing and _ledge(hit):
			_begin_hang()
		elif pushing and climb_elapsed < climb_duration and not is_on_ceiling():
			mode = Mode.CLIMB
			climb_elapsed += delta
			velocity = Vector3.UP * climb_speed * (1.0 - 0.65 * climb_elapsed / climb_duration)
		else:
			# Contact is independent of the jump button. Releasing forward or
			# exhausting the climb budget starts a brief hold, then a capped slip.
			if mode != Mode.WALL_SLIP:
				mode = Mode.WALL_SLIP
				slip_start = physics_time
				velocity = Vector3.ZERO
				last_event = "wall slip"
			if physics_time - slip_start >= wall_cling_time:
				velocity.y = move_toward(
					velocity.y, -wall_slip_speed, wall_slip_acceleration * delta
				)
			velocity = Vector3.UP * velocity.y - wall_normal * 0.3
	move_and_slide()


# Sweep upward before moving over the lip. Resolve jump/crouch order at the end.
func _pull(delta: float) -> void:
	mantle_elapsed += delta
	var progress := minf(mantle_elapsed / maxf(0.01, mantle_duration), 1.0)
	var target := mantle_origin.lerp(mantle_destination, smoothstep(0.53, 1.0, progress))
	target.y = lerpf(mantle_origin.y, mantle_destination.y, smoothstep(0.0, 0.53, progress))
	var motion := target - global_position
	if motion.length_squared() > 0.00000001 and move_and_collide(motion):
		_drop()
		return
	if progress < 1.0:
		return
	var pair := crouch_real_seconds - jump_real_seconds
	var recent := (
		physics_time - jump_pressed_at <= superglide_window
		and physics_time - crouch_pressed_at <= superglide_window
	)
	var direction := wished_direction if wished_direction != Vector3.ZERO else -wall_normal
	next_wall = physics_time + 0.2
	if recent and crouch_order > jump_order and pair >= 0.0 and pair <= superglide_pair_time:
		velocity = direction * maxf(superglide_speed, mantle_entry_speed)
		_launch(superglide_up, "SUPERGLIDE")
		glide_end = physics_time + 0.35
		_stance(true, true)
	elif physics_time - jump_pressed_at <= jump_buffer:
		velocity = direction * normal_speed
		_launch(jump_velocity, "mantle jump")
	else:
		flight_time = 0.0
		mode = Mode.GROUND
		velocity = wished_direction * normal_speed + Vector3.DOWN * 0.5
		block_auto_jump = true
		last_event = "mantle complete"
		apply_floor_snap()
	move_and_slide()


# Smooth the view independently of physics. Use horizontal speed for FOV and HUD.
func _process(delta: float) -> void:
	var speed := _horizontal_velocity().length()
	var blend := 1.0 - exp(-view_response * delta)
	var target := standing_head_y + tuck_offset - (standing_height - capsule.height)
	head_group.position.y = lerpf(head_group.position.y, target, blend)
	var boost := clampf((speed - normal_speed) / maxf(1.0, superglide_speed - normal_speed), 0, 1)
	if mode == Mode.SLIDE:
		boost = maxf(boost, 0.42)
	if physics_time < glide_end:
		boost = 1.0
	camera.fov = lerpf(camera.fov, minf(175.0, base_fov + boost * fov_boost), blend)
	if speedometer:
		speedometer.text = "speed: %.2f" % speed
	if jump_timecount:
		jump_timecount.text = (
			"jump fatigue time left: %.2f"
			% maxf(0.0, fatigue_start + fatigue_recovery - physics_time)
		)
	debug_label.visible = show_debug
	if show_debug:
		debug_label.text = (
			"%s   %.2f m/s   vertical %.2f\nCrouch %s   Lurch %.3f s (%d)\nMantle %.3f s left   Last: %s"
			% [
				Mode.keys()[mode],
				speed,
				velocity.y,
				is_currently_crouching,
				maxf(0, lurch_end - physics_time),
				lurch_count,
				maxf(0, mantle_duration - mantle_elapsed) if mode == Mode.MANTLE else 0.0,
				last_event
			]
		)


func _controls_active() -> bool:
	return DisplayServer.get_name() == "headless" or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
