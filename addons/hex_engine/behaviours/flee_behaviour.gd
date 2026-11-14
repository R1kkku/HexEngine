class_name FleeBehaviour
extends HexBehaviour

## Flee Behaviour: Escapes threat when health is low or panicked.
## Replicates FleeBehaviour.cs from HexEngine v3.4.22.

@export var flee_speed: float = 6.0
@export var flee_distance: float = 18.0
@export var run_anim: String = "run"
@export var anim_blend: float = 0.2

var flee_target: Node3D = null

func open() -> void:
	if hex_ai and is_instance_valid(hex_ai.enemy_to_attack):
		flee_target = hex_ai.enemy_to_attack
		_calculate_flee_destination()


func main(delta: float) -> void:
	if not hex_ai:
		return
	
	if hex_ai.has_reached_destination(2.0):
		# Reached safe distance, switch to alert
		hex_ai.change_state(HexAI.State.ALERT)
	else:
		hex_ai.play_animation(run_anim, anim_blend)


func _calculate_flee_destination() -> void:
	if not flee_target or not hex_ai:
		return
	
	var away_dir = (hex_ai.global_position - flee_target.global_position).normalized()
	away_dir.y = 0.0
	var flee_dest = hex_ai.global_position + (away_dir * flee_distance)
	hex_ai.move_to(flee_dest, flee_speed)


func close() -> void:
	flee_target = null

