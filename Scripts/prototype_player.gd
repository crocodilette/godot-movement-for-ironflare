extends CharacterBody3D

## variables ##
# constants

# node references
@onready var world_model = $WorldModel
@onready var head_group = $Head
@onready var camera = $Head/HeadCamera
@onready var jump_timer = $JumpTimer
@onready var speedometer = $UserInterface/Speedometer
@onready var jump_timecount = $UserInterface/JumpTime

@onready var environment_collision = $CollisionShape3D
@onready var COLLISION_HEIGHT = environment_collision.shape.height;
# mouse motion related
var mouse_rotation_x: float;
var mouse_rotation_y: float;
@export var mouse_sensitivity: float = 0.1;

# player motion settings
@export var normal_speed := 5.0;
@export var slow_speed := 4.6;
@export var jump_velocity := 5.3;

# player states
var is_currently_crouching = false;
var is_currently_sliding = false;
var is_currently_on_wall = false;

## Source-like movement settings
# air movement variables
var air_cap := 0.85;
var air_accel := 800.0;
var air_move_speed := 500.0;
# ground movement variables
var ground_acceleration := 14.0;
var ground_decceleration := 10.0;
var ground_friction := 6.0;
# misc 
var wished_direction  = Vector3.ZERO;
@export var bhop_mode = true;


## functions ##
func _enter_tree():
	set_multiplayer_authority(str(self.name).to_int())
	
# system-related #
func _ready():
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	camera.current = true
	print("ready")

func _unhandled_input(event):
	if Input.is_action_just_pressed("esc_back"):
		print("escape")
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		# reticle.hide() show it back with a signal from pause menu
	if event is InputEventMouseMotion:
		rotate_y(deg_to_rad(-event.relative.x) * mouse_sensitivity)
		head_group.rotate_x(deg_to_rad(-event.relative.y) * mouse_sensitivity)
		head_group.rotation.x = clamp(head_group.rotation.x, -PI/2, PI/2)

func get_move_speed() -> float:
	return slow_speed if Input.is_action_pressed("sprint") else normal_speed;

func clip_velocity(normal: Vector3, overbounce: float, _delta) -> void:
	var backoff := self.velocity.dot(normal) * overbounce
	if backoff >= 0: return
	var change := normal * backoff
	self.velocity -= change
	
	var adjust := self.velocity.dot(normal)
	if adjust > 0.0:
		self.velocity -= normal * adjust

func is_surface_too_step(normal: Vector3) -> bool:
	var max_slope_angle_dot = Vector3(0,1,0).rotated(Vector3(1.0,0,0), self.floor_max_angle).dot(Vector3(0,1,0))
	if normal.dot(Vector3(0,1,0)) < max_slope_angle_dot:
		return true;  
	return false;

# physics handlers #
func _handle_air_physics(delta) -> void:	
	# gravity 
	self.velocity += get_gravity() * delta	
	#Source-like strafing
	var current_speed_in_wished_direction = self.velocity.dot(wished_direction)
	var capped_speed = min((air_move_speed * wished_direction).length(), air_cap)
	var add_speed_till_cap = capped_speed - current_speed_in_wished_direction
	if add_speed_till_cap > 0:
		var accel_speed = air_accel * air_move_speed * delta;
		accel_speed = min(accel_speed, add_speed_till_cap)
		self.velocity += accel_speed * wished_direction 
	if is_on_wall():
		if is_surface_too_step(get_wall_normal()):
			self.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING;
		else:
			self.motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED;
		clip_velocity(get_wall_normal(), 1, delta)

func _handle_ground_physics(delta) -> void:
	var current_speed_in_wished_direction = self.velocity.dot(wished_direction)
	var add_speed_till_cap = get_move_speed() - current_speed_in_wished_direction
	if add_speed_till_cap > 0:
		var accel_speed = ground_acceleration * delta * get_move_speed()
		accel_speed = min(accel_speed, add_speed_till_cap)
		self.velocity += accel_speed * wished_direction
	
	# friction
	var control = max(self.velocity.length(), ground_decceleration)
	var drop = control * ground_friction * delta
	var new_speed = max(self.velocity.length() - drop, 0.0)
	if self.velocity.length() > 0:
		new_speed /= self.velocity.length();
	self.velocity *= new_speed


func _physics_process(delta):
	## movement related
	var input_dir = Input.get_vector("strafe_left", "strafe_right", "forward", "backward").normalized()
	wished_direction = self.global_basis * Vector3(input_dir.x, 0, input_dir.y)
	if is_on_floor():
		if Input.is_action_just_pressed("jump") or (bhop_mode and Input.is_action_pressed("jump")):
			if jump_timer.time_left == 0:
				self.velocity.y = jump_velocity
			else:
				self.velocity.y = jump_velocity/1.5;
			jump_timer.start()
		_handle_ground_physics(delta)
	else:
		_handle_air_physics(delta)
	# crouch
	if Input.is_action_just_pressed("crouch") and not is_currently_crouching:
		environment_collision.shape.height/=1.5;
		environment_collision.position.y -= (COLLISION_HEIGHT - COLLISION_HEIGHT/1.5)/2;
		is_currently_crouching = true;
	if Input.is_action_just_released("crouch") and is_currently_crouching:
		environment_collision.shape.height *= 1.5;
		environment_collision.position.y += (COLLISION_HEIGHT - COLLISION_HEIGHT/1.5)/2;
		is_currently_crouching = false;
		
	move_and_slide()
	

func _process(delta):
	speedometer.text = "speed: %.2f" % self.velocity.length();
	jump_timecount.text = "jump fatigue time left: %.2f" % jump_timer.time_left;
