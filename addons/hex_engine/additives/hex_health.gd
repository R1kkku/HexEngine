class_name HexHealth
extends Node

## Health and Damage Component for HexEngine agents.
## Handles hit points, damage mitigation, flinch, and death triggering.

signal health_changed(current: float, maximum: float)
signal damage_taken(amount: float, attacker: Node)
signal died(killer: Node)

@export var max_health: float = 100.0
@export var current_health: float = 100.0
@export var is_invulnerable: bool = false

var is_dead: bool = false
var hex_agent: Node = null

func _ready() -> void:
	current_health = max_health
	if get_parent() is CharacterBody3D:
		hex_agent = get_parent()


func take_damage(amount: float, attacker: Node = null) -> void:
	if is_dead or is_invulnerable:
		return
	
	current_health = maxf(0.0, current_health - amount)
	health_changed.emit(current_health, max_health)
	damage_taken.emit(amount, attacker)
	
	if current_health <= 0.0:
		is_dead = true
		died.emit(attacker)
		if hex_agent and hex_agent.has_method("die"):
			hex_agent.die(attacker)
	else:
		if hex_agent and hex_agent.has_method("take_hit"):
			hex_agent.take_hit(attacker)


func heal(amount: float) -> void:
	if is_dead:
		return
	current_health = minf(max_health, current_health + amount)
	health_changed.emit(current_health, max_health)


func revive(health_amount: float = -1.0) -> void:
	is_dead = false
	current_health = max_health if health_amount <= 0.0 else minf(max_health, health_amount)
	health_changed.emit(current_health, max_health)

