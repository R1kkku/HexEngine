class_name CompanionBehaviour
extends HexBehaviour

## Companion Behaviour: Follows player or party member and assists in combat.
## Replicates CompanionBehaviour.cs from HexEngine v3.4.22.

@export var follow_target: Node3D = null
@export var follow_distance: float = 3.5
@export var run_distance_threshold: float = 7.0
@export var walk_speed: float = 3.0
@export var run_speed: float = 5.5

@export var idle_anim: String = "idle"
@export var walk_anim: String = "walk"
@export var run_anim: String = "run"
@export var anim_blend: float = 0.25

func open() -> void:
	pass

func main(delta: float) -> void:
	if not hex_ai or not is_instance_valid(follow_target):
		return
	
	var dist = hex_ai.global_position.distance_to(follow_target.global_position)
	
	if dist > run_distance_threshold:
		# Run to catch up
		hex_ai.move_to(follow_target.global_position, run_speed)
		hex_ai.play_animation(run_anim, anim_blend)
	elif dist > follow_distance:
		# Walk alongside
		hex_ai.move_to(follow_target.global_position, walk_speed)
		hex_ai.play_animation(walk_anim, anim_blend)
	else:
		# Close enough, stay idle
		hex_ai.stop_moving()
		hex_ai.play_animation(idle_anim, anim_blend)

func close() -> void:
	pass

