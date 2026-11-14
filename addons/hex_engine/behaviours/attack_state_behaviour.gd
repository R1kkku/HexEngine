class_name AttackStateBehaviour
extends HexBehaviour

## Attack State Behaviour: Combat, Chasing, Strafing, and Coordinated Strikes.
## Replicates AttackStateBehaviour.cs from HexEngine v3.4.22.

signal attack_launched(attack_index: int, damage: float)
signal attack_ended()

@export_group("Speeds & Distances")
@export var chase_speed: float = 5.0
@export var turn_speed: float = 6.0
@export var distance_from_enemy: float = 2.5
@export var attack_distance: float = 1.8
@export var distance_tolerance: float = 0.8
@export var move_backwards_distance: float = 1.2
@export var move_backwards_speed: float = 2.5

@export_group("Animations")
@export var idle_anim: String = "combat_idle"
@export var chase_anim: String = "run"
@export var move_back_anim: String = "walk_backwards"
@export var left_strafe_anim: String = "strafe_left"
@export var right_strafe_anim: String = "strafe_right"
@export var anim_blend: float = 0.2

@export_group("Strafing")
@export var can_strafe: bool = true
@export var strafe_speed: float = 2.5
@export var strafe_time_range: Vector2 = Vector2(2.0, 4.0)
@export var strafe_wait_range: Vector2 = Vector2(0.5, 1.5)

@export_group("Attacks")
@export var attack_anims: Array[String] = ["attack_1", "attack_2"]
@export var attack_damages: Array[float] = [15.0, 25.0]
@export var attack_durations: Array[float] = [1.0, 1.4]
@export var attack_in_intervals: bool = false
@export var attack_interval_range: Vector2 = Vector2(1.5, 3.5)

@export_group("Allies Call")
@export var call_others: bool = true
@export var call_radius: float = 15.0

enum CombatSubState { CHASE, STANDOFF, STRAFE, ATTACKING, BACKING_OFF }
var sub_state: CombatSubState = CombatSubState.CHASE

var strafe_timer: float = 0.0
var strafe_direction: int = 1 # 1 = right, -1 = left
var attack_interval_timer: float = 0.0
var has_attack_token: bool = false
var is_busy_attacking: bool = false
var attack_busy_timer: float = 0.0

var target_lost_timer: float = 0.0
var target_memory_time: float = 3.0
var last_known_target_pos: Vector3 = Vector3.ZERO

func open() -> void:
	sub_state = CombatSubState.CHASE
	has_attack_token = false
	is_busy_attacking = false
	attack_interval_timer = randf_range(attack_interval_range.x, attack_interval_range.y)
	
	if call_others and hex:
		_call_nearby_allies()


func main(delta: float) -> void:
	if not hex_ai or not is_instance_valid(hex_ai.enemy_to_attack):
		# Target is dead or gone
		hex_ai.enemy_to_attack = null
		hex_ai.change_state(HexAI.State.ALERT)
		return
	
	var target = hex_ai.enemy_to_attack
	var dist: float = hex_ai.global_position.distance_to(target.global_position)
	last_known_target_pos = target.global_position
	
	# Rotate towards enemy
	hex_ai.face_target(target.global_position, turn_speed, delta)
	
	if is_busy_attacking:
		attack_busy_timer -= delta
		if attack_busy_timer <= 0.0:
			_finish_attack()
		return
	
	# Interval attack timer check if not using manager
	if attack_in_intervals:
		attack_interval_timer -= delta
		if attack_interval_timer <= 0.0:
			has_attack_token = true
			attack_interval_timer = randf_range(attack_interval_range.x, attack_interval_range.y)
	
	# Combat logic based on distance
	if dist > (distance_from_enemy + distance_tolerance):
		# Chase target
		sub_state = CombatSubState.CHASE
		hex_ai.move_to(target.global_position, chase_speed)
		hex_ai.play_animation(chase_anim, anim_blend)
	elif dist < move_backwards_distance:
		# Too close, back away
		sub_state = CombatSubState.BACKING_OFF
		var back_dir = (hex_ai.global_position - target.global_position).normalized()
		var back_pos = hex_ai.global_position + (back_dir * 2.0)
		hex_ai.move_to(back_pos, move_backwards_speed)
		hex_ai.play_animation(move_back_anim, anim_blend)
	else:
		# In combat range: Standoff / Strafe / Strike
		if has_attack_token and dist <= (attack_distance + 0.5):
			_execute_attack()
		else:
			_handle_standoff_and_strafe(delta, target)


func _handle_standoff_and_strafe(delta: float, target: Node3D) -> void:
	if can_strafe:
		strafe_timer -= delta
		if strafe_timer <= 0.0:
			# Toggle strafe direction and pick new duration
			strafe_direction = -strafe_direction
			strafe_timer = randf_range(strafe_time_range.x, strafe_time_range.y)
		
		# Calculate strafe tangent around target
		var to_ai = (hex_ai.global_position - target.global_position).normalized()
		var tangent = Vector3.UP.cross(to_ai) * strafe_direction
		var strafe_pos = hex_ai.global_position + (tangent * 2.0)
		hex_ai.move_to(strafe_pos, strafe_speed)
		
		var anim = right_strafe_anim if strafe_direction > 0 else left_strafe_anim
		hex_ai.play_animation(anim, anim_blend)
	else:
		hex_ai.stop_moving()
		hex_ai.play_animation(idle_anim, anim_blend)


func _execute_attack() -> void:
	is_busy_attacking = true
	has_attack_token = false
	hex_ai.stop_moving()
	
	var chosen_idx = 0
	if attack_anims.size() > 1:
		chosen_idx = randi() % attack_anims.size()
	
	var anim_name = attack_anims[chosen_idx] if not attack_anims.is_empty() else "attack_1"
	var duration = attack_durations[chosen_idx] if chosen_idx < attack_durations.size() else 1.0
	var damage = attack_damages[chosen_idx] if chosen_idx < attack_damages.size() else 15.0
	
	attack_busy_timer = duration
	hex_ai.play_animation(anim_name, 0.1)
	attack_launched.emit(chosen_idx, damage)
	
	# Deliver damage to target if within range
	if is_instance_valid(hex_ai.enemy_to_attack) and hex_ai.enemy_to_attack.has_method("take_damage"):
		hex_ai.enemy_to_attack.take_damage(damage, hex_ai)


func _finish_attack() -> void:
	is_busy_attacking = false
	attack_ended.emit()
	if hex_ai.enemy_manager:
		hex_ai.enemy_manager.notify_attack_finished(hex_ai)


func grant_attack_token() -> void:
	has_attack_token = true


func _call_nearby_allies() -> void:
	var tree = hex_ai.get_tree()
	if not tree:
		return
	var allies = tree.get_nodes_in_group("HexEnemy")
	for ally in allies:
		if ally == hex_ai or not is_instance_valid(ally):
			continue
		if ally.has_method("receive_ally_call"):
			var d = hex_ai.global_position.distance_to(ally.global_position)
			if d <= call_radius:
				ally.receive_ally_call(hex_ai.enemy_to_attack)


func close() -> void:
	is_busy_attacking = false
	has_attack_token = false
	if hex_ai and hex_ai.enemy_manager:
		hex_ai.enemy_manager.notify_attack_finished(hex_ai)

