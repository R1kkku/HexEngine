class_name MMORPGPlayer
extends CharacterBody3D

## 3D MMORPG Player Controller for testing HexEngine & SpacetimeDB.
## Supports configurable Threat generation, Tank Taunts, Boss Raiding,
## and Multi-Skill Combat.
##
## Controls:
## - Left Click (Key 1): Basic Attack (1.0x threat)
## - Key 2: Heavy Cleave (2.0x damage, 3.0x threat!)
## - Key 3 (or 'T'): Tank Taunt (instant 1.5x top threat, pulls aggro from other players!)
## - Right Click: Throw distraction rock

@export_group("Player Combat Stats")
@export var move_speed: float = 6.0
@export var jump_velocity: float = 4.5
@export var base_attack_damage: int = 25
@export var attack_range: float = 4.0

@export_group("Threat / Aggro Configuration")
## Multiplies damage dealt into threat points. (Tanks can set to 3.0 or 5.0!)
@export var threat_multiplier: float = 1.0
## Flat bonus threat added to every attack
@export var flat_threat_bonus: int = 0
## Whether this player character plays the Tank role
@export var is_tank_role: bool = false

@export_group("Network & Camera")
@export var bridge: SpacetimeDBBridge = null
@export var camera_pivot: Node3D = null

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var send_timer: float = 0.0

# Targeting System
var selected_target: Node = null
var target_indicator_mesh: MeshInstance3D = null

func _ready() -> void:
	add_to_group("Player")
	
	if is_tank_role and threat_multiplier == 1.0:
		threat_multiplier = 3.5 # Default tank threat multiplier
	
	var enemy_mgr = HexEnemyManager.new()
	enemy_mgr.name = "HexEnemyManager"
	add_child(enemy_mgr)
	
	_create_target_reticle()


func _create_target_reticle() -> void:
	target_indicator_mesh = MeshInstance3D.new()
	var torus = TorusMesh.new()
	torus.inner_radius = 0.9
	torus.outer_radius = 1.15
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.2, 0.2, 0.8)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.1, 0.1)
	torus.material = mat
	target_indicator_mesh.mesh = torus
	target_indicator_mesh.visible = false
	get_parent().call_deferred("add_child", target_indicator_mesh)


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= gravity * delta

	if Input.is_action_just_pressed("ui_accept") and is_on_floor():
		velocity.y = jump_velocity

	var input_dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var direction = (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	
	if direction:
		velocity.x = direction.x * move_speed
		velocity.z = direction.z * move_speed
	else:
		velocity.x = move_toward(velocity.x, 0, move_speed)
		velocity.z = move_toward(velocity.z, 0, move_speed)

	move_and_slide()

	# Keep target reticle positioned under targeted mob/boss
	if is_instance_valid(selected_target):
		target_indicator_mesh.visible = true
		target_indicator_mesh.global_position = selected_target.global_position + Vector3(0, 0.05, 0)
	else:
		if is_instance_valid(target_indicator_mesh):
			target_indicator_mesh.visible = false

	# Sync position to SpacetimeDB at 10 Hz
	send_timer += delta
	if send_timer >= 0.1:
		send_timer = 0.0
		if bridge:
			bridge.send_player_transform(global_position, rotation.y)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_select_and_attack_mob(base_attack_damage, 1.0, "basic_attack")
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_throw_distraction()
	elif event is InputEventKey and event.pressed:
		if event.keycode == KEY_2:
			# Key 2: Heavy Cleave (2x damage, 3x threat!)
			_select_and_attack_mob(base_attack_damage * 2, 3.0, "heavy_cleave")
		elif event.keycode == KEY_3 or event.keycode == KEY_T:
			# Key 3 / T: Tank Taunt (Pulls boss aggro from other players!)
			_execute_tank_taunt()


func _select_and_attack_mob(damage: int, threat_scale: float, skill_id: String) -> void:
	var tree = get_tree()
	if not tree:
		return
	
	var closest_mob: Node = null
	var min_dist: float = attack_range
	
	for mob in tree.get_nodes_in_group("ClientMob") + tree.get_nodes_in_group("HexEnemy"):
		if not is_instance_valid(mob):
			continue
		var dist = global_position.distance_to(mob.global_position)
		if dist < min_dist:
			min_dist = dist
			closest_mob = mob
	
	if closest_mob:
		selected_target = closest_mob
		
		# Calculate total threat generated based on properties inside Godot!
		var total_threat = int((float(damage) * threat_multiplier * threat_scale) + float(flat_threat_bonus))
		print("[Player] %s on %s (Dmg: %d, Threat: %d)" % [skill_id, closest_mob.name, damage, total_threat])
		
		# Offline Local Damage
		var health = closest_mob.get_node_or_null("HexHealth")
		if health and health.has_method("take_damage"):
			health.take_damage(damage, self)
		
		# Server-authoritative damage & threat to SpacetimeDB
		if closest_mob is HexClientMob and bridge:
			bridge.call_attack_mob(closest_mob.mob_entity_id, damage, total_threat, skill_id)


func _execute_tank_taunt() -> void:
	if is_instance_valid(selected_target) and selected_target is HexClientMob and bridge:
		print("[Player] TAUNT triggered on %s! Forcing aggro to Tank!" % selected_target.name)
		bridge.call_taunt_mob(selected_target.mob_entity_id)


func _throw_distraction() -> void:
	var forward = -global_transform.basis.z.normalized()
	var throw_target = global_position + (forward * 8.0)
	print("[Player] Threw distraction noise at: ", throw_target)
	
	var distraction = HexDistraction.new()
	distraction.distraction_radius = 12.0
	get_parent().add_child(distraction)
	distraction.global_position = throw_target
	distraction.trigger_distraction()
	distraction.queue_free()
	
	if bridge:
		bridge.call_distract(throw_target, 12.0)
