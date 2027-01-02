extends CharacterBody3D
## V7. Single-player FPS controller. Units are metres, seconds and degrees.
## A + jump, W, D, then tap S to reverse. Mirror A/D for the other side.
## Each wall plane allows one climb before landing. Wall jumps and ledge grabs remain available.
## Push into a wall to accelerate up. Release forward to accelerate down.
## The attachment expires even when switching directions. Crouch/back drops early.
## Release forward on a ledge grab to hang. Forward pulls up, crouch/back drops, jump bounces.
## Hold jump and crouch during the pull for an assisted superglide. Turn and scroll
## up during a jump to redirect momentum. Wheel down requests a buffered jump.
## Required: Head/HeadCamera, CollisionShape3D with an upright CapsuleShape3D.
## Input Map: forward, backward, strafe_left, strafe_right, crouch, jump.
## Optional: sprint (walk modifier), esc_back. Leave wheel bindings out of Input Map.
## F3 toggles movement telemetry. Escape releases mouse, left click recaptures.

## Porting: feed held controls once per fixed step, plus ordered presses between
## steps. Keep input sampling, world queries, collision resolution and rendering
## in the host. All movement timers below use simulation seconds.

enum BounceZone { MINI, GREEN, NEUTRAL }
enum Mode { GROUND, AIR, SLIDE, CLIMB, HANG, MANTLE }

enum StrafeStep { IDLE, EXPECT_FORWARD, EXPECT_SIDE, EXPECT_BACK }

@export_group("Movement")
## Degrees of camera rotation per pixel of mouse travel.
@export var mouse_sensitivity := 0.1
## Default auto-sprint speed in metres per second.
@export var normal_speed := 7.0
## Walking speed while the optional sprint modifier is held.
@export var slow_speed := 4.6
## Initial upward speed of a fully recovered ground jump.
@export var jump_velocity := 5.3
## Allow holding jump to hop again on touchdown.
@export var bhop_mode := true
## How quickly horizontal speed approaches the requested ground speed.
@export var ground_acceleration := 14.0
## Rate at which the ground removes horizontal speed outside a slide.
@export var ground_friction := 6.0
## Acceleration multiplier for steering while airborne.
@export var air_accel := 12.0
## Speed cap along the requested air direction, independent of total speed.
@export var air_cap := 0.85
## Seconds to remember an early jump press before contact.
@export var jump_buffer := 0.105
## First part of recovery stays at minimum height. Velocity scales with sqrt(height).
@export_range(0.0, 1.0) var minimum_jump_height_ratio := 0.31
## Seconds at minimum jump height immediately after landing.
@export var fatigue_hold := 0.15
## Total seconds from landing to full jump height, including the hold.
@export var fatigue_recovery := 0.80
@export_group("Crouch and slide")
## Crouched height as a fraction of standing capsule height.
@export_range(0.5, 0.95) var crouch_ratio := 0.667
## Maximum walking speed while crouched.
@export var crouch_speed := 2.6
## Fraction of sprint speed needed to begin a slide on the ground.
@export var slide_threshold := 0.90  # Fraction of normal speed
## Lower entry threshold for crouching as you land, relative to sprint speed.
@export_range(0.1, 1.0) var landing_slide_threshold := 0.46
## Fraction of takeoff speed carried through an airborne directional reversal.
@export_range(0.0, 1.0) var turn_carry := 0.72
## Extra speed once per crouch press. A landing can continue an existing slide.
@export var slide_boost := 1.7
## Ceiling for ordinary input-driven gains, including repeated slide jumps.
## A faster launch or downhill speed is retained. Zero uses sprint + slide boost.
@export_range(0, 40, 0.1) var movement_speed_limit := 0.0
## Minimum seconds between slide boosts.
@export var slide_cooldown := 1.15
## Exponential speed loss per second during a slide.
@export var slide_drag := 0.68
## Raise the feet when crouching in midair to clear obstacles.
@export var air_tuck := true
@export_group("Lurch and wheel")
## Treat upward wheel steps as forward lurch presses.
@export var wheel_up_forward := true
## Buffer a jump when scrolling down.
@export var wheel_down_jump := true
## Multiplier for wheel detents and fractional touchpad events.
@export_range(0.1, 5.0) var scroll_sensitivity := 1.0
## Maximum forward wheel presses accepted per physics tick.
@export_range(1, 16) var max_wheel_steps := 5
## Seconds after a jump during which directional presses can redirect speed.
@export var lurch_window := 0.4
## Maximum turn per press for ordinary lurches. Opposing inputs brake instead.
@export_range(0, 45, 0.5) var lurch_degrees := 7.0
## Maximum stored turn for a cluster of presses, replenished over physics time.
@export_range(0, 90, 1) var lurch_burst_degrees := 14.0
## Rate at which the shared keyboard and wheel turning allowance refills.
@export_range(0, 1440, 10) var lurch_degrees_per_second := 420.0
## Speed change per opposing press. Four early taps reverse a 6.5 m/s bounce.
@export_range(0, 5, 0.1) var reverse_impulse := 2.0
## Limit on speed gained in the new direction after braking through zero.
@export_range(0, 4, 0.1) var reverse_speed := 1.5
## Turn rate for a deliberate side-to-side reversal in the post-jump lurch window.
@export_range(0, 1800, 10) var strafe_turn_rate := 1140.0
## Require real lateral momentum before allowing an assisted reversal.
@export var strafe_min_speed := 2.2
@export_group("Traversal")
## Zero uses the player's collision mask. Include solid geometry only.
@export_flags_3d_physics var traversal_mask := 0
## Extra distance beyond the capsule radius to search for a wall.
@export var wall_reach := 0.21
## Seconds of uninterrupted wall contact. Releasing or resuming W never resets it.
@export_range(0.05, 3, 0.01) var wall_cling_time := 1.2
## Net upward acceleration in m/s² while pushing into a wall.
@export_range(0, 40, 0.1) var wall_climb_acceleration := 9.0
## Hard upward limit during powered climbing only. Falls keep their signed speed.
@export_range(0.1, 12, 0.1) var wall_max_climb_speed := 3.8
## Net downward acceleration in m/s² while attached without climbing.
@export_range(0, 40, 0.1) var wall_fall_acceleration := 10.0
## Seconds after every detach before any wall can be grabbed or bounced from.
@export_range(0, 2, 0.01) var wall_reattach_cooldown := 0.32
## Outward speed of the small automatic push at active expiry, in m/s.
@export var last_effort_outward := 1.65
## Upward impulse added at active expiry, in m/s.
@export var last_effort_up := 1.25
## Exponential loss of lateral speed per second during a climb or slip.
@export_range(0, 6, 0.05) var wall_friction := 1.1
## Acceleration from steering sideways on a wall in metres per second squared.
@export var wall_steering := 9.0
## Maximum speed steering can supply. Faster existing momentum decays naturally.
@export var wall_steer_limit := 3.0
## Seconds to pull up and move across a ledge.
@export var mantle_duration := 0.32
## Reject bounce inputs from the ground jump burst while still allowing grabs.
@export_range(0, 0.35, 0.005) var wall_jump_lockout := 0.14
## Velocity away from the wall added to preserved sideways motion.
@export var wall_jump_speed := 6.5
@export_group("Bounce zones")
## Vertical distance above and below the attachment point that gives a high bounce.
@export_range(0.05, 2, 0.05) var green_half_height := 0.5
## Launch speed at the lower edge of the green band.
@export var green_bottom_up := 7.0
## Launch speed at the upper edge of the green band.
@export var green_top_up := 5.0
## Launch speed below the band.
@export var mini_bounce_up := 2.5
## Launch speed above the band.
@export var neutral_bounce_up := 3.0
@export_group("Superglide")
## Accept simultaneous holds or either press order anywhere in the pull.
@export var easy_superglide := true
## Seconds before completion during which a pair of presses is accepted.
@export var superglide_window := 0.45
## Largest separation in seconds between the two discrete presses.
@export var superglide_pair_time := 0.40
## Minimum horizontal launch speed on a successful superglide.
@export var superglide_speed := 12.4
## Upward launch speed of a superglide.
@export var superglide_up := 3.4
@export_group("View")
## Maximum extra degrees of field of view at high speed.
@export var fov_boost := 10.0
## Smoothing rate for camera height and FOV. Higher values respond faster.
@export var view_response := 14.0
## Show movement telemetry on startup. F3 toggles it during play.
@export var show_debug := false

## Pitch pivot whose height follows the stance.
@onready var head_group: Node3D = $Head
## Player camera that receives the speed-based FOV effect.
@onready var camera: Camera3D = $Head/HeadCamera
## Movement collider resized for crouching and standing.
@onready var environment_collision: CollisionShape3D = $CollisionShape3D
## Optional HUD label displaying horizontal speed.
@onready var speedometer := get_node_or_null("UserInterface/Speedometer") as Label
## Optional HUD label displaying remaining fatigue in seconds.
@onready var jump_timecount := get_node_or_null("UserInterface/JumpTime") as Label
## Current movement state, used to select one physics handler.
var mode := Mode.AIR
## Actual stance, which can remain crouched beneath a low ceiling.
var is_currently_crouching := false
## Normalized movement input expressed horizontally in world space.
var wished_direction := Vector3.ZERO
## Reusable full-height overlap query for standing and ledge clearance.
var clearance_query := PhysicsShapeQueryParameters3D.new()
## Private shape copy so changing this player's stance affects only this instance.
var capsule: CapsuleShape3D
## Original capsule height, including the rounded ends.
var standing_height: float
## Shortened height clamped to at least the capsule diameter.
var crouched_height: float
## Local height of the capsule bottom relative to the player origin.
var feet_offset_y: float
## Initial local head height to restore when standing.
var standing_head_y: float
## Camera field of view before any movement boost.
var base_fov: float
## Runtime label used for the F3 overlay.
var debug_label: Label
## Host-supplied acceleration, sampled once at the start of each step.
var gravity_vector := Vector3.ZERO
## Floor contact normal from the preceding solve. Zero means airborne.
var floor_contact := Vector3.ZERO
## Wall contact normal from the preceding solve. Zero means no contact.
var wall_contact := Vector3.ZERO
## Jump button state used for automatic hopping and assisted mantles.
var jump_held := false
## True while crouch is held, even if the stance is blocked.
var crouch_held := false
## Optional walking modifier.
var walk_held := false
## Signed side intent at the latest physics step.
var held_side := 0.0
## Elapsed simulation seconds for gameplay windows and cooldowns.
var physics_time := 0.0
## Simulation timestamp of the latest jump request, cleared when consumed.
var jump_pressed_at := -10.0
## Simulation timestamp of the latest crouch press for slide and glide timing.
var crouch_pressed_at := -10.0
## Counter ordering discrete jump and crouch presses.
var press_serial := 0
## Sequence number of the most recent jump press.
var jump_order := 0
## Sequence number of the most recent crouch press.
var crouch_order := 0
## Earliest simulation time at which another slide boost can apply.
var next_slide := 0.0
## Earliest simulation time at which another wall catch is allowed.
var next_wall := 0.0
## Simulation time when this jump's air-redirection window closes.
var lurch_end := -10.0
## Time until which a superglide maintains its full FOV boost.
var glide_end := -10.0
## World-space faces that already provided climbing acceleration since takeoff.
var climbed_walls: Array[Plane] = []
## Outward horizontal unit normal of the current wall.
var wall_normal := Vector3.ZERO
## Fixed world height of the player origin when this attachment began.
var attachment_y := 0.0
## Deadline shared by the wall and any ledge hang reached during that attachment.
var wall_expires_at := 0.0
## Ledge capture time for the short pause before pulling over the lip.
var hang_started_at := 0.0
## Automatic push protection ends at the reattachment deadline.
var automatic_push := false
## Collision-checked world position of the player origin above the ledge.
var mantle_destination := Vector3.ZERO
## World position of the player at the start of the pull.
var mantle_origin := Vector3.ZERO
## Simulation seconds spent in the current mantle.
var mantle_elapsed := 0.0
## Horizontal approach speed available to carry into a superglide.
var mantle_entry_speed := 0.0
## Unconsumed fractional wheel steps, X for up and Y for down.
var wheel_fraction := Vector2.ZERO
## World-space directions captured at press time for this physics tick.
var pending_directions: Array[Vector3] = []
## First press after the jump in this tick. Earlier presses belong to the approach.
var after_jump_index := 0
## Forward wheel steps already accepted during the current tick.
var wheel_count := 0
## Number of directional taps processed since the latest launch.
var lurch_count := 0
## Extra capsule height offset used to lift the feet during an airborne crouch.
var tuck_offset := 0.0
## Prevent a held jump from overriding a slide or a completed mantle.
var block_auto_jump := false
## Simulation timestamp of the landing that began jump recovery.
var fatigue_start := -100.0
## Continuous seconds airborne, used to ignore tiny floor interruptions.
var flight_time := 0.0
## Speed at ground takeoff used when redirecting into a landing slide.
var takeoff_speed := 0.0
## First valid bounce press time after a ground jump.
var wall_jump_allowed_at := -10.0
## Crouch press already checked for a boost, preventing repeated awards.
var boosted_crouch_order := 0
## Unused angle available for ordinary lurches during this burst.
var remaining_turn_degrees := 0.0
## Bounce direction shielded from held inward input until release or landing.
var protected_normal := Vector3.ZERO
## Remember an assisted jump and crouch chord until the mantle finishes.
var glide_queued := false
## World-space side direction to finish the active reversal toward.
var strafe_target := Vector3.ZERO
## Direction of the forward press that defines the reversal arc.
var strafe_pivot := Vector3.ZERO
## Next required press for the current jump's optional strafe assist.
var strafe_step := StrafeStep.IDLE
## Sign of the held side at takeoff (-1 left, +1 right).
var launch_side := 0.0
## Side held at the jump event, even if released before the physics tick.
var requested_side := 0.0
## Saved lateral takeoff momentum available only after completing the sequence.
var strafe_entry_speed := 0.0
## Ordered local key presses since the previous tick. Wheel notches are excluded.
var strafe_presses: Array[Vector3] = []
## Last movement action displayed in the debug overlay.
var last_event := "-"
## Horizontal world-space view direction, ignoring camera pitch.
var facing := Vector3.FORWARD

# ---- Godot adapters: scene setup and input ----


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
	var probe := CapsuleShape3D.new()
	# Keep floor contact from counting as a blocked standing position.
	probe.radius = maxf(capsule.radius - 0.003, 0.001)
	probe.height = maxf(standing_height - 0.006, probe.radius * 2.0)
	clearance_query.shape = probe
	clearance_query.exclude = [get_rid()]
	crouched_height = maxf(standing_height * crouch_ratio, 2.0 * capsule.radius)
	feet_offset_y = environment_collision.position.y - standing_height * 0.5
	standing_head_y = head_group.position.y
	base_fov = camera.fov
	camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _create_debug_overlay() -> void:
	var hud := CanvasLayer.new()
	hud.layer = 20
	add_child(hud)
	debug_label = Label.new()
	debug_label.position = Vector2(14, 100)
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
			_clear_presses()
			_reset_strafe()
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
				_tap(Vector3.FORWARD, true)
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
	if event.is_action_pressed("forward"):
		_tap(Vector3.FORWARD)
	if event.is_action_pressed("backward"):
		_tap(Vector3.BACK)
	if event.is_action_pressed("strafe_left"):
		_tap(Vector3.LEFT)
	if event.is_action_pressed("strafe_right"):
		_tap(Vector3.RIGHT)


func _request_jump() -> void:
	requested_side = signf(Input.get_axis("strafe_left", "strafe_right"))
	if is_on_floor():
		strafe_presses.clear()
	after_jump_index = pending_directions.size()
	jump_pressed_at = physics_time
	press_serial += 1
	jump_order = press_serial


func _tap(local_direction: Vector3, wheel := false) -> void:
	var direction := (global_basis * local_direction).slide(Vector3.UP).normalized()
	if pending_directions.size() < 24:
		pending_directions.append(direction)
	# Keep separate edges in order, including down/up taps between ticks.
	if not wheel and strafe_presses.size() < 24:
		strafe_presses.append(local_direction)


func _controls_active() -> bool:
	return DisplayServer.get_name() == "headless" or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	# Host boundary: sample state before any collision query changes it.
	gravity_vector = get_gravity()
	floor_contact = get_floor_normal() if is_on_floor() else Vector3.ZERO
	wall_contact = get_wall_normal() if is_on_wall() else Vector3.ZERO
	var active := _controls_active()
	var axes := Vector2.ZERO
	if active:
		axes = Input.get_vector("strafe_left", "strafe_right", "forward", "backward")
	crouch_held = active and Input.is_action_pressed("crouch")
	jump_held = active and Input.is_action_pressed("jump")
	walk_held = active and InputMap.has_action("sprint") and Input.is_action_pressed("sprint")
	held_side = signf(axes.x)
	facing = (-global_basis.z).slide(Vector3.UP).normalized()
	wished_direction = (global_basis * Vector3(axes.x, 0, axes.y)).slide(Vector3.UP).normalized()
	_step_movement(delta, axes.y < -0.1)
	# A mantle sweeps its own path. Other modes use the same collision solve.
	if mode != Mode.MANTLE:
		move_and_slide()
	_clear_presses()


func _clear_presses() -> void:
	pending_directions.clear()
	strafe_presses.clear()
	wheel_count = 0
	after_jump_index = 0


# ---- Movement dispatch. Inputs are sampled before entering this function. ----
func _step_movement(delta: float, forward: bool) -> void:
	physics_time += delta
	if not jump_held:
		block_auto_jump = false
	var grounded := floor_contact != Vector3.ZERO
	var jump_buffered := physics_time - jump_pressed_at <= jump_buffer
	# Compare the time the press arrived, not when it gets consumed. An early
	# wheel notch must never become a valid bounce by waiting in the buffer.
	var bounce_requested := jump_buffered and jump_pressed_at >= wall_jump_allowed_at
	if mode == Mode.MANTLE:
		_pull(delta, jump_buffered)
		return
	if grounded:
		var landed := flight_time >= 0.06
		_on_floor(landed)
		_stance(crouch_held, true)
		var auto_jump := bhop_mode and jump_held and not block_auto_jump
		_ground(delta, jump_buffered or auto_jump, landed)
		if mode == Mode.AIR:
			_air_steer(delta, false)
	else:
		flight_time += delta
		if mode in [Mode.CLIMB, Mode.HANG]:
			_wall_move(delta, forward, bounce_requested)
		else:
			_stance(crouch_held, false)
			if wall_contact != Vector3.ZERO:
				takeoff_speed = 0.0
			mode = Mode.AIR
			if not _try_wall(forward, bounce_requested, delta):
				velocity += gravity_vector * delta
				_air_steer(delta)


func _on_floor(landed: bool) -> void:
	if landed:
		fatigue_start = physics_time
		if crouch_held and jump_held:
			block_auto_jump = true
	if mode in [Mode.CLIMB, Mode.HANG]:
		_start_wall_cooldown()
	climbed_walls.clear()
	flight_time = 0.0
	protected_normal = Vector3.ZERO
	lurch_end = -1.0
	_reset_strafe()
	# Shift the origin without moving the tucked capsule or camera in world space.
	if tuck_offset > 0.0:
		global_position.y += tuck_offset
		environment_collision.position.y -= tuck_offset
		head_group.position.y -= tuck_offset
		tuck_offset = 0.0


# ---- Horizontal movement, ground and jump rules ----
func _horizontal_velocity() -> Vector3:
	return Vector3(velocity.x, 0, velocity.z)


func _set_horizontal_velocity(horizontal: Vector3) -> void:
	velocity.x = horizontal.x
	velocity.z = horizontal.z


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
func _ground(delta: float, jump: bool, landed: bool) -> void:
	var speed := _horizontal_velocity().length()
	var threshold := normal_speed * (landing_slide_threshold if landed else slide_threshold)
	# Opposing air acceleration can erase most of the old axis during an A-W-D turn.
	# Carry speed only on an intentional crouch landing, never through an impact.
	if (
		landed
		and is_currently_crouching
		and wall_contact == Vector3.ZERO
		and takeoff_speed >= threshold
	):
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
		var side := requested_side if physics_time - jump_pressed_at <= jump_buffer else 0.0
		if side == 0.0:
			side = held_side
		_launch(jump_velocity * _jump_scale(), "slide jump" if sliding else "jump")
		var lateral := _horizontal_velocity().dot(facing.cross(Vector3.UP)) * side
		if side != 0.0 and lateral >= strafe_min_speed:
			launch_side = side
			strafe_entry_speed = lateral
			strafe_step = StrafeStep.EXPECT_FORWARD
		return
	if sliding:
		var downhill := gravity_vector.slide(floor_contact)
		_set_horizontal_velocity(
			_horizontal_velocity() * exp(-slide_drag * delta) + downhill * delta
		)
		_accelerate(wished_direction, 2.0, 3.0 * delta)
		return
	var target := (
		crouch_speed if is_currently_crouching else (slow_speed if walk_held else normal_speed)
	)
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
	_reset_strafe()
	remaining_turn_degrees = lurch_burst_degrees
	last_event = label


# Air acceleration used to cancel outward velocity whenever W remained held.
# Remove only the inward part of that input. Releasing it restores free steering.
func _air_steer(delta: float, apply_acceleration := true) -> void:
	var steering := wished_direction
	if automatic_push and physics_time >= next_wall:
		automatic_push = false
		protected_normal = Vector3.ZERO
	if protected_normal != Vector3.ZERO:
		if steering.dot(protected_normal) < -0.01:
			steering = steering.slide(protected_normal)
		elif physics_time >= lurch_end:
			protected_normal = Vector3.ZERO
	if protected_normal == Vector3.ZERO and _strafe_arc(delta):
		return
	if apply_acceleration:
		_accelerate(steering, air_cap, air_accel * normal_speed * delta)
	_lurch(delta)


func _reset_strafe() -> void:
	strafe_step = StrafeStep.IDLE
	strafe_target = Vector3.ZERO
	strafe_pivot = Vector3.ZERO
	strafe_entry_speed = 0.0
	launch_side = 0.0


# No change to velocity while waiting for the final S edge. Ordinary air
# acceleration and the existing small lurches continue during the setup.
func _strafe_arc(delta: float) -> bool:
	if wall_contact != Vector3.ZERO or strafe_turn_rate <= 0.0:
		_reset_strafe()
		return false
	if strafe_target == Vector3.ZERO:
		if physics_time >= lurch_end:
			_reset_strafe()
			return false
		for key in strafe_presses:
			if strafe_step == StrafeStep.IDLE:
				break
			if key == Vector3.FORWARD:
				strafe_step = StrafeStep.EXPECT_SIDE
				strafe_pivot = facing
			elif strafe_step == StrafeStep.EXPECT_SIDE and key.x == -launch_side:
				strafe_step = StrafeStep.EXPECT_BACK
			elif strafe_step == StrafeStep.EXPECT_BACK and key == Vector3.BACK:
				strafe_target = facing.cross(Vector3.UP) * -launch_side
				strafe_step = StrafeStep.IDLE
				# Recover at most the lateral speed lost while entering the sequence.
				var current := _horizontal_velocity()
				var heading := current.normalized() if current.length() > 0.01 else strafe_pivot
				_set_horizontal_velocity(heading * maxf(current.length(), strafe_entry_speed))
				last_event = "neo strafe"
				break
			elif key.x != launch_side or strafe_step != StrafeStep.EXPECT_FORWARD:
				_reset_strafe()
				break
	if strafe_target == Vector3.ZERO:
		return false
	var horizontal := _horizontal_velocity()
	var angle := horizontal.signed_angle_to(strafe_target, Vector3.UP)
	# Nearly opposite vectors have an ambiguous turn sign. Follow the pivot.
	if absf(angle) > deg_to_rad(150.0):
		var pivot_angle := horizontal.signed_angle_to(strafe_pivot, Vector3.UP)
		if pivot_angle * angle < 0.0:
			angle -= signf(angle) * TAU
	var step := deg_to_rad(strafe_turn_rate) * delta
	_turn_horizontal(horizontal, clampf(angle, -step, step))
	if absf(angle) <= step:
		strafe_target = Vector3.ZERO
		strafe_pivot = Vector3.ZERO
	return true


# Both strafe arcs and regular taps rotate momentum without adding speed.
func _turn_horizontal(horizontal: Vector3, angle: float) -> void:
	_set_horizontal_velocity(
		horizontal.rotated(Vector3.UP, angle).limit_length(horizontal.length())
	)


# Keyboard and wheel presses use the same response. The held input filter
# never discards a fresh press. Wheel input is already bounded at ingestion.
func _lurch(delta: float, first_press := 0) -> void:
	if physics_time >= lurch_end:
		return
	remaining_turn_degrees = minf(
		lurch_burst_degrees, remaining_turn_degrees + lurch_degrees_per_second * delta
	)
	var strength := clampf((lurch_end - physics_time) / maxf(lurch_window * 0.65, 0.001), 0, 1)
	for index in range(first_press, pending_directions.size()):
		var direction := pending_directions[index]
		var horizontal := _horizontal_velocity()
		var speed := horizontal.length()
		var projection := horizontal.dot(direction)
		# A nearly opposite tap brakes along the requested axis. This also
		# handles exactly 180 degrees, where clockwise and counterclockwise tie.
		if projection < -0.70 * speed or (protected_normal != Vector3.ZERO and speed < 0.001):
			_accelerate(direction, reverse_speed, reverse_impulse * strength)
		elif speed > 0.001:
			var turn := horizontal.signed_angle_to(direction, Vector3.UP)
			var limit := deg_to_rad(minf(lurch_degrees * strength, remaining_turn_degrees))
			turn = clampf(turn, -limit, limit)
			_turn_horizontal(horizontal, turn)
			remaining_turn_degrees = maxf(0.0, remaining_turn_degrees - absf(rad_to_deg(turn)))
		lurch_count += 1


# Geometry queries use world space. Keep the player's original foot offset.
func _mask() -> int:
	return traversal_mask if traversal_mask else collision_mask


func _can_stand_at(at: Vector3) -> bool:
	var center := at + Vector3.UP * (feet_offset_y + standing_height * 0.5)
	clearance_query.transform = Transform3D(Basis.IDENTITY, center)
	clearance_query.collision_mask = _mask()
	return get_world_3d().direct_space_state.intersect_shape(clearance_query, 1).is_empty()


# Keep feet planted on the floor. In air, raise the feet and preserve head height.
func _stance(wants_crouch: bool, grounded: bool) -> void:
	if wants_crouch == is_currently_crouching:
		return
	var change := standing_height - crouched_height
	if wants_crouch:
		if air_tuck and not grounded and flight_time > 0.025:
			tuck_offset = change
	else:
		# Extend down first in air. A ledge beneath the tucked feet blocks release.
		if not _can_stand_at(global_position):
			return
		tuck_offset = 0.0
	capsule.height = crouched_height if wants_crouch else standing_height
	environment_collision.position.y = feet_offset_y + tuck_offset + capsule.height * 0.5
	is_currently_crouching = wants_crouch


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
	if not _can_stand_at(destination):
		return false
	# Sweep up first, then across, so a ceiling or overhang rejects the route.
	var lift := Vector3.UP * (destination.y - global_position.y)
	var apex := global_transform.translated(lift)
	if test_move(global_transform, lift) or test_move(apex, destination - apex.origin):
		return false
	mantle_destination = destination
	return true


# Match the surface rather than the collider. This handles tiled walls and
# separate faces of one building. Keep all planes so A -> B -> A stays blocked.
func _already_climbed(normal: Vector3, point: Vector3) -> bool:
	for surface in climbed_walls:
		if surface.normal.dot(normal) > 0.98 and absf(surface.distance_to(point)) < 0.1:
			return true
	return false


# A jump lockout suppresses only the bounce. Forward can still catch a wall immediately.
func _try_wall(forward: bool, jump_buffered: bool, delta: float) -> bool:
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
	if not hit and wall_contact != Vector3.ZERO:
		hit = _wall(-wall_contact.slide(Vector3.UP).normalized())
	if not hit:
		return false
	var normal: Vector3 = hit.normal
	wall_normal = normal.slide(Vector3.UP).normalized()
	# A direct buffered bounce counts as contact at zero relative height.
	attachment_y = global_position.y
	if jump_buffered:
		_bounce()
		return true
	if not forward or wished_direction.dot(-wall_normal) < 0.25 or facing.dot(-wall_normal) < 0.25:
		return false
	# A jump above bypasses this check. A ledge already within reach still
	# permits a mantle, without granting a second powered climb.
	var repeated_face := _already_climbed(normal, hit.position)
	if repeated_face and not _ledge(hit):
		return false
	# Close the probe gap with a swept move before attaching.
	var gap := (global_position - (hit.position as Vector3)).dot(wall_normal) - capsule.radius
	if gap > 0.003:
		move_and_collide(-wall_normal * (gap - 0.003))
	takeoff_speed = 0.0
	_reset_strafe()
	protected_normal = Vector3.ZERO
	mantle_entry_speed = _horizontal_velocity().length()
	wall_expires_at = physics_time + wall_cling_time
	if repeated_face or _ledge(hit):
		_begin_hang()
		return true
	climbed_walls.append(Plane(normal, hit.position))
	mode = Mode.CLIMB
	last_event = "wall catch"
	_integrate_wall(delta, true)
	return true


func _begin_hang() -> void:
	mode = Mode.HANG
	hang_started_at = physics_time
	velocity = Vector3.ZERO
	jump_pressed_at = -10.0
	last_event = "grab"


# One global cooldown covers leaving the wall by any route, including landing,
# losing contact, jumping, dropping, timing out and completing a mantle.
func _start_wall_cooldown() -> void:
	next_wall = physics_time + wall_reattach_cooldown
	automatic_push = false
	_reset_strafe()


func _drop() -> void:
	_start_wall_cooldown()
	mode = Mode.AIR
	last_event = "wall detach"
	# Do not replace vertical or lateral velocity on release.


# ---- Wall launches. Only manual jumps consult the attachment-relative band. ----
func _bounce_zone(offset_y: float) -> BounceZone:
	if offset_y < -green_half_height:
		return BounceZone.MINI
	if offset_y > green_half_height:
		return BounceZone.NEUTRAL
	return BounceZone.GREEN


func _bounce_speed(offset_y: float) -> float:
	match _bounce_zone(offset_y):
		BounceZone.MINI:
			return mini_bounce_up
		BounceZone.NEUTRAL:
			return neutral_bounce_up
	var fraction := 0.5 + 0.5 * offset_y / maxf(green_half_height, 0.001)
	return lerpf(green_bottom_up, green_top_up, fraction)


func _bounce(last_effort := false) -> void:
	_start_wall_cooldown()
	takeoff_speed = 0.0
	var tangent := _horizontal_velocity().slide(wall_normal)
	var outward := last_effort_outward if last_effort else wall_jump_speed
	var up := (
		velocity.y + last_effort_up
		if last_effort
		else _bounce_speed(global_position.y - attachment_y)
	)
	velocity = tangent + wall_normal * outward
	automatic_push = last_effort
	protected_normal = wall_normal
	_launch(up, "last effort" if last_effort else "wall jump")
	# A scroll can follow jump before another physics step. Consume it once.
	if not last_effort:
		_lurch(0.0, after_jump_index)


# Project onto the wall's horizontal tangent. Retain approach speed even when
# it exceeds the steering limit. An obstacle can still stop us via move_and_slide.
func _wall_drift(delta: float) -> Vector3:
	var tangent := Vector3.UP.cross(wall_normal).normalized()
	var speed := velocity.dot(tangent) * exp(-wall_friction * delta)
	var input_along_wall := wished_direction.dot(tangent)
	if absf(input_along_wall) > 0.01:
		var target := signf(input_along_wall) * wall_steer_limit
		if speed * signf(input_along_wall) < wall_steer_limit:
			speed = move_toward(speed, target, wall_steering * absf(input_along_wall) * delta)
	return tangent * speed


# Keep the signed incoming Y speed. Gravity is already included in these net
# accelerations. The horizontal contact bias keeps the capsule near the face.
func _integrate_wall(delta: float, pushing: bool) -> void:
	var acceleration := wall_climb_acceleration if pushing else -wall_fall_acceleration
	var vertical := velocity.y + acceleration * delta
	if pushing:
		vertical = minf(vertical, wall_max_climb_speed)
	velocity = _wall_drift(delta) + Vector3.UP * vertical - wall_normal * 0.3


func _wall_move(delta: float, forward: bool, jump_buffered: bool) -> void:
	var pushing := forward and wished_direction.dot(-wall_normal) > 0.20
	var assist := (
		mode == Mode.HANG
		and forward
		and easy_superglide
		and crouch_held
		and (jump_buffered or jump_held)
	)
	if jump_buffered and not assist:
		_bounce()
	elif (crouch_held and not assist) or wished_direction.dot(wall_normal) > 0.25:
		_drop()
	elif physics_time >= wall_expires_at:
		if pushing:
			_bounce(true)
		else:
			_drop()
	elif mode == Mode.HANG:
		if forward and (physics_time - hang_started_at >= 0.055 or assist):
			glide_queued = assist
			mode = Mode.MANTLE
			mantle_origin = global_position
			mantle_elapsed = 0.0
			jump_pressed_at = -10.0
			crouch_pressed_at = -10.0
			last_event = "mantle"
			return
	else:
		var hit := _wall(-wall_normal)
		if not hit or wall_normal.dot(hit.normal) < 0.8:
			_drop()
		elif pushing and _ledge(hit):
			_begin_hang()
		else:
			_integrate_wall(delta, pushing)


# Sweep upward before moving over the lip. Resolve jump/crouch order at the end.
func _pull(delta: float, jump_buffered: bool) -> void:
	# Remember an easy chord even if both keys are released before the lip.
	if easy_superglide and crouch_held and (jump_held or jump_buffered):
		glide_queued = true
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
	var pair := crouch_pressed_at - jump_pressed_at
	var recent := (
		physics_time - jump_pressed_at <= superglide_window
		and physics_time - crouch_pressed_at <= superglide_window
	)
	var direction := wished_direction if wished_direction != Vector3.ZERO else -wall_normal
	_start_wall_cooldown()
	var correct_order := easy_superglide or (crouch_order > jump_order and pair >= 0.0)
	if glide_queued or (recent and correct_order and absf(pair) <= superglide_pair_time):
		velocity = direction * maxf(superglide_speed, mantle_entry_speed)
		_launch(superglide_up, "SUPERGLIDE")
		glide_end = physics_time + 0.35
		_stance(true, true)
	elif jump_buffered:
		velocity = direction * normal_speed
		_launch(jump_velocity, "mantle jump")
	else:
		flight_time = 0.0
		mode = Mode.GROUND
		velocity = wished_direction * normal_speed + Vector3.DOWN * 0.5
		block_auto_jump = true
		last_event = "mantle complete"
		apply_floor_snap()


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
	if not show_debug:
		if debug_label:
			debug_label.hide()
		return
	if not debug_label:
		_create_debug_overlay()
	debug_label.show()
	_update_debug(speed)


func _update_debug(speed: float) -> void:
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
	var attached := mode in [Mode.CLIMB, Mode.HANG]
	debug_label.text += (
		"\nWall %.2f s   Cooldown %.2f s   Strafe %s"
		% [
			maxf(0.0, wall_expires_at - physics_time) if attached else 0.0,
			maxf(0.0, next_wall - physics_time),
			StrafeStep.keys()[strafe_step] if strafe_target == Vector3.ZERO else "TURNING"
		]
	)
	if attached:
		var offset_y := global_position.y - attachment_y
		debug_label.text += (
			"\n%s  Height %+.2f m  Bounce %.2f m/s"
			% [BounceZone.keys()[_bounce_zone(offset_y)], offset_y, _bounce_speed(offset_y)]
		)
