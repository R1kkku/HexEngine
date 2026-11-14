class_name SurprisedStateBehaviour
extends HexBehaviour

## Surprised State Behaviour: Initial shock reaction upon spotting hostile.
## Replicates SurprisedStateBehaviour.cs from HexEngine v3.4.22.

@export_group("Animations")
@export var surprised_anim: String = "surprised"
@export var anim_blend: float = 0.2
@export var duration: float = 0.8
@export var turn_speed: float = 8.0

var timer: float = 0.0

func open() -> void:
	timer = duration
	if hex_ai:
		hex_ai.stop_moving()
		hex_ai.play_animation(surprised_anim, anim_blend)


func main(delta: float) -> void:
	if not hex_ai:
		return
	
	if is_instance_valid(hex_ai.enemy_to_attack):
		hex_ai.face_target(hex_ai.enemy_to_attack.global_position, turn_speed, delta)
	
	timer -= delta
	if timer <= 0.0:
		hex_ai.change_state(HexAI.State.ATTACK)


func close() -> void:
	pass

