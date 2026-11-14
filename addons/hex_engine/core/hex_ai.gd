class_name HexAI
extends CharacterBody3D

## Central HexEngine Controller for Godot 4.
## Faithfully ports HexAI.cs from HexEngine Engine v3.4.22:
## - Full 9-state finite state machine
## - NavigationAgent3D 3D pathfinding with avoidance
## - Sensory vision (FOV cone, sight height limits, line of sight)
## - Waypoints patrol (loops, ping-pong, random wander)
## - Attack slot coordination & intervals
## - Distractions, Hit cooldowns, Death calls

signal state_changed(old_state: int, new_state: int)
signal enemy_acquired(target: Node3D)
signal enemy_lost()
signal death_triggered(killer: Node)

enum State {
	NORMAL,
	ALERT,
	ATTACK,
	SURPRISED,
	DISTRACTED,
	HIT,
	DEATH,
	FLEE,
	COMPANION
}

@export_group("State Configuration")
@export var initial_state: State = State.NORMAL
@export var friendly: bool = false
@export var use_surprised_state: bool = true
@export var check_enemy_contact: bool = true
@export var enemy_contact_radius: float = 1.8
@export var death_call_radius: float = 12.0

@export_group("Death & Corpse")
@export var death_anim: String = "death"
@export var destroy_on_death: bool = true
@export var time_before_destroy: float = 5.0

@export_group("References")
@export var nav_agent: NavigationAgent3D = null
@export var anim_player: AnimationPlayer = null
@export var collision_shape: CollisionShape3D = null
@export var enemy_manager: HexEnemyManager = null

# Core Subsystems
var vision: HexVision = null
var waypoints: HexWaypoints = null
var anim_bridge: HexAnimationBridge = null

# Active State & Target
var current_state: State = State.NORMAL
var previous_state: State = State.NORMAL
var active_behaviour: HexBehaviour = null
var enemy_to_attack: Node3D = null

# Navigation & Movement
var current_target_destination: Vector3 = Vector3.ZERO
var target_speed: float = 3.0
var is_moving: bool = false
var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)

# State Behaviour Instances
var normal_behaviour: NormalStateBehaviour = null
var alert_behaviour: AlertStateBehaviour = null
var attack_behaviour: AttackStateBehaviour = null
var hit_behaviour: HitStateBehaviour = null
var surprised_behaviour: SurprisedStateBehaviour = null
var distracted_behaviour: DistractedStateBehaviour = null
var flee_behaviour: FleeBehaviour = null
var companion_behaviour: CompanionBehaviour = null

func _ready() -> void:
	add_to_group("HexEnemy")
	
	# Setup NavigationAgent3D
	if not nav_agent:
		nav_agent = get_node_or_null("NavigationAgent3D")
		if not nav_agent:
			nav_agent = NavigationAgent3D.new()
			add_child(nav_agent)
	
	nav_agent.path_desired_distance = 0.5
	nav_agent.target_desired_distance = 0.8
	nav_agent.avoidance_enabled = true
	nav_agent.velocity_computed.connect(_on_velocity_computed)
	
	# Setup Collision Shape
	if not collision_shape:
		collision_shape = get_node_or_null("CollisionShape3D")
	
	# Setup Animation Bridge
	if not anim_player:
		anim_player = get_node_or_null("AnimationPlayer")
	anim_bridge = HexAnimationBridge.new()
	if anim_player:
		anim_bridge.setup(anim_player)
	
	# Setup Vision
	vision = HexVision.new()
	vision.setup(self)
	
	# Setup Waypoints
	waypoints = HexWaypoints.new()
	waypoints.setup(global_position)
	
	# Initialize Behaviour child nodes if present, or create defaults
	_init_behaviours()
	
	# Enter initial state
	change_state(initial_state)


func _init_behaviours() -> void:
	normal_behaviour = _get_or_create_behaviour(NormalStateBehaviour)
	alert_behaviour = _get_or_create_behaviour(AlertStateBehaviour)
	attack_behaviour = _get_or_create_behaviour(AttackStateBehaviour)
	hit_behaviour = _get_or_create_behaviour(HitStateBehaviour)
	surprised_behaviour = _get_or_create_behaviour(SurprisedStateBehaviour)
	distracted_behaviour = _get_or_create_behaviour(DistractedStateBehaviour)
	flee_behaviour = _get_or_create_behaviour(FleeBehaviour)
	companion_behaviour = _get_or_create_behaviour(CompanionBehaviour)


func _get_or_create_behaviour(type_class) -> HexBehaviour:
	for child in get_children():
		if is_instance_of(child, type_class):
			var b = child as HexBehaviour
			b.hex_ai = self
			return b
	
	var new_b = type_class.new()
	new_b.hex_ai = self
	add_child(new_b)
	return new_b


func _physics_process(delta: float) -> void:
	if current_state == State.DEATH:
		return
	
	# Apply Gravity
	if not is_on_floor():
		velocity.y -= gravity * delta
	
	# Update sensory vision and enemy detection
	_update_sensors(delta)
	
	# Tick active behaviour
	if active_behaviour:
		active_behaviour.main(delta)
	
	# Navigation movement
	if is_moving and nav_agent:
		if not nav_agent.is_navigation_finished():
			var next_pos: Vector3 = nav_agent.get_next_path_position()
			var move_dir: Vector3 = (next_pos - global_position)
			move_dir.y = 0.0
			move_dir = move_dir.normalized()
			
			var target_vel = move_dir * target_speed
			target_vel.y = velocity.y
			
			if nav_agent.avoidance_enabled:
				nav_agent.set_velocity(target_vel)
			else:
				velocity.x = target_vel.x
				velocity.z = target_vel.z
				move_and_slide()
				
			face_target(next_pos, 5.0, delta)
		else:
			is_moving = false
			velocity.x = 0.0
			velocity.z = 0.0
			move_and_slide()
	else:
		velocity.x = move_toward(velocity.x, 0, target_speed)
		velocity.z = move_toward(velocity.z, 0, target_speed)
		move_and_slide()


func _on_velocity_computed(safe_velocity: Vector3) -> void:
	velocity.x = safe_velocity.x
	velocity.z = safe_velocity.z
	move_and_slide()


func _update_sensors(delta: float) -> void:
	if friendly:
		return
	
	# Vision evaluation
	var v_state: int = 0
	if current_state == State.ALERT:
		v_state = 1
	elif current_state == State.ATTACK:
		v_state = 2
	
	var vision_res: Dictionary = vision.check_vision(v_state, delta)
	var spotted_enemy = vision_res.get("found_enemy")
	
	if spotted_enemy and spotted_enemy != enemy_to_attack:
		set_enemy(spotted_enemy)
	
	# Physical contact radius check
	if check_enemy_contact and not enemy_to_attack:
		_check_enemy_proximity_contact()


func _check_enemy_proximity_contact() -> void:
	var tree = get_tree()
	if not tree:
		return
	var players = tree.get_nodes_in_group("Player")
	for p in players:
		if not (p is Node3D):
			continue
		var dist = global_position.distance_to(p.global_position)
		if dist <= enemy_contact_radius:
			set_enemy(p)
			break


func change_state(new_state: State) -> void:
	if current_state == State.DEATH:
		return
	
	if active_behaviour:
		active_behaviour.close()
	
	previous_state = current_state
	current_state = new_state
	
	match current_state:
		State.NORMAL:
			active_behaviour = normal_behaviour
		State.ALERT:
			active_behaviour = alert_behaviour
		State.ATTACK:
			active_behaviour = attack_behaviour
		State.SURPRISED:
			active_behaviour = surprised_behaviour
		State.DISTRACTED:
			active_behaviour = distracted_behaviour
		State.HIT:
			active_behaviour = hit_behaviour
		State.FLEE:
			active_behaviour = flee_behaviour
		State.COMPANION:
			active_behaviour = companion_behaviour
		State.DEATH:
			active_behaviour = null
	
	if active_behaviour:
		active_behaviour.open()
	
	state_changed.emit(previous_state, current_state)


func set_enemy(target: Node3D) -> void:
	if friendly or current_state == State.DEATH:
		return
	
	enemy_to_attack = target
	enemy_acquired.emit(target)
	
	# Register with EnemyManager if target has one
	if is_instance_valid(target):
		var manager = target.get_node_or_null("HexEnemyManager")
		if manager and manager is HexEnemyManager:
			enemy_manager = manager
			enemy_manager.register_attacker(self)
	
	if use_surprised_state and current_state != State.ATTACK:
		change_state(State.SURPRISED)
	else:
		change_state(State.ATTACK)


func move_to(destination: Vector3, speed: float) -> void:
	current_target_destination = destination
	target_speed = speed
	is_moving = true
	if nav_agent:
		nav_agent.target_position = destination


func stop_moving() -> void:
	is_moving = false
	velocity.x = 0.0
	velocity.z = 0.0
	if nav_agent:
		nav_agent.target_position = global_position


func has_reached_destination(tolerance: float = 1.0) -> bool:
	if not nav_agent:
		return global_position.distance_to(current_target_destination) <= tolerance
	return nav_agent.is_navigation_finished() or global_position.distance_to(current_target_destination) <= tolerance


func face_target(target_pos: Vector3, turn_speed: float, delta: float) -> void:
	var look_pos: Vector3 = target_pos
	look_pos.y = global_position.y
	var dir: Vector3 = (look_pos - global_position).normalized()
	if dir.length_squared() > 0.001:
		var target_basis = Basis.looking_at(dir, Vector3.UP)
		global_transform.basis = global_transform.basis.slerp(target_basis, clampf(turn_speed * delta, 0.0, 1.0))


func play_animation(anim_name: String, blend_time: float = 0.25) -> void:
	if anim_bridge:
		anim_bridge.play_anim(anim_name, blend_time)


func take_hit(attacker: Node = null) -> void:
	if current_state == State.DEATH:
		return
	
	if attacker and attacker is Node3D and not friendly:
		enemy_to_attack = attacker
	
	if hit_behaviour and hit_behaviour.can_react_to_hit():
		change_state(State.HIT)
	elif enemy_to_attack and current_state != State.ATTACK:
		change_state(State.ATTACK)


func die(killer: Node = null) -> void:
	if current_state == State.DEATH:
		return
	
	change_state(State.DEATH)
	stop_moving()
	play_animation(death_anim, 0.1)
	death_triggered.emit(killer)
	
	# Alert nearby allies
	_call_death_allies()
	
	# Disable colliders
	if collision_shape:
		collision_shape.set_deferred("disabled", true)
	
	if destroy_on_death:
		var timer = get_tree().create_timer(time_before_destroy)
		timer.timeout.connect(queue_free)


func distract(distraction_pos: Vector3) -> void:
	if current_state == State.ATTACK or current_state == State.DEATH:
		return
	
	if distracted_behaviour:
		distracted_behaviour.trigger(distraction_pos)
		change_state(State.DISTRACTED)


func receive_ally_call(target: Node3D) -> void:
	if current_state == State.ATTACK or current_state == State.DEATH:
		return
	if is_instance_valid(target):
		set_enemy(target)


func grant_attack_token() -> void:
	if attack_behaviour:
		attack_behaviour.grant_attack_token()


func is_dead() -> bool:
	return current_state == State.DEATH


func _call_death_allies() -> void:
	var tree = get_tree()
	if not tree:
		return
	var allies = tree.get_nodes_in_group("HexEnemy")
	for ally in allies:
		if ally == self or not is_instance_valid(ally):
			continue
		if ally.has_method("receive_ally_call") and is_instance_valid(enemy_to_attack):
			var d = global_position.distance_to(ally.global_position)
			if d <= death_call_radius:
				ally.receive_ally_call(enemy_to_attack)

