class_name HexEnemyManager
extends Node

## Attack slot and token manager for HexEngine.
## Replicates HexAIEnemyManager from HexEngine v3.4.22.
## Prevents hordes of mobs from dogpiling/attacking simultaneously,
## coordinating directional attacks (front attack, back attack, flanking, random token slots).

@export var attack_interval: float = 2.5
@export var max_simultaneous_attackers: int = 2
@export var enable_attack_coordination: bool = true

var targeted_by: Array[Node] = []
var active_attackers: Array[Node] = []
var attack_timer: float = 0.0
var attack_dir_cycle: int = 0
var target_entity: Node3D = null

func _ready() -> void:
	if get_parent() is Node3D:
		target_entity = get_parent() as Node3D


func _physics_process(delta: float) -> void:
	if not enable_attack_coordination or targeted_by.is_empty():
		return
	
	attack_timer += delta
	if attack_timer >= attack_interval:
		attack_timer = 0.0
		_dispatch_next_attack()


func register_attacker(ai_agent: Node) -> void:
	if not targeted_by.has(ai_agent):
		targeted_by.append(ai_agent)


func unregister_attacker(ai_agent: Node) -> void:
	targeted_by.erase(ai_agent)
	active_attackers.erase(ai_agent)


func notify_attack_finished(ai_agent: Node) -> void:
	active_attackers.erase(ai_agent)


func _dispatch_next_attack() -> void:
	# Clean up dead or invalid agents
	targeted_by = targeted_by.filter(func(a): return is_instance_valid(a) and not a.is_dead())
	active_attackers = active_attackers.filter(func(a): return is_instance_valid(a) and not a.is_dead())
	
	if targeted_by.is_empty():
		return
	
	if active_attackers.size() >= max_simultaneous_attackers:
		return
	
	# Select candidate using directional cycle (Front, Back, Random)
	var candidate: Node = null
	attack_dir_cycle = (attack_dir_cycle + 1) % 3
	
	match attack_dir_cycle:
		0:
			candidate = _get_front_attacker()
		1:
			candidate = _get_back_attacker()
		2:
			candidate = _get_random_attacker()
	
	if candidate and not active_attackers.has(candidate):
		active_attackers.append(candidate)
		if candidate.has_method("grant_attack_token"):
			candidate.grant_attack_token()


func _get_front_attacker() -> Node:
	if not target_entity:
		return _get_random_attacker()
	
	var best_ai: Node = null
	var highest_dot: float = -2.0
	var forward: Vector3 = -target_entity.global_transform.basis.z.normalized()
	
	for ai in targeted_by:
		if active_attackers.has(ai):
			continue
		var dir: Vector3 = (ai.global_position - target_entity.global_position).normalized()
		var dot: float = forward.dot(dir)
		if dot > highest_dot:
			highest_dot = dot
			best_ai = ai
	
	return best_ai if best_ai else _get_random_attacker()


func _get_back_attacker() -> Node:
	if not target_entity:
		return _get_random_attacker()
	
	var best_ai: Node = null
	var lowest_dot: float = 2.0
	var forward: Vector3 = -target_entity.global_transform.basis.z.normalized()
	
	for ai in targeted_by:
		if active_attackers.has(ai):
			continue
		var dir: Vector3 = (ai.global_position - target_entity.global_position).normalized()
		var dot: float = forward.dot(dir)
		if dot < lowest_dot:
			lowest_dot = dot
			best_ai = ai
	
	return best_ai if best_ai else _get_random_attacker()


func _get_random_attacker() -> Node:
	var available = targeted_by.filter(func(a): return not active_attackers.has(a))
	if available.is_empty():
		return null
	return available[randi() % available.size()]

