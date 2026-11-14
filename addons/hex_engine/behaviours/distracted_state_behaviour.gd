class_name DistractedStateBehaviour
extends HexBehaviour

## Distracted State Behaviour: Investigates sound or visual distraction.
## Replicates DistractedStateBehaviour.cs from HexEngine v3.4.22.

@export_group("Timers & Animations")
@export var move_speed: float = 3.5
@export var investigate_duration: float = 4.0
@export var move_anim: String = "walk"
@export var investigate_anim: String = "look_around"
@export var anim_blend: float = 0.25

var distraction_point: Vector3 = Vector3.ZERO
var is_investigating: bool = false
var investigate_timer: float = 0.0

func trigger(point: Vector3) -> void:
	distraction_point = point
	is_investigating = false
	if hex_ai:
		hex_ai.move_to(distraction_point, move_speed)
		hex_ai.play_animation(move_anim, anim_blend)


func open() -> void:
	is_investigating = false
	investigate_timer = 0.0
	if hex_ai and distraction_point != Vector3.ZERO:
		hex_ai.move_to(distraction_point, move_speed)
		hex_ai.play_animation(move_anim, anim_blend)


func main(delta: float) -> void:
	if not hex_ai:
		return
	
	if is_investigating:
		investigate_timer -= delta
		if investigate_timer <= 0.0:
			# Finished investigating, return to alert or normal
			hex_ai.change_state(HexAI.State.ALERT)
	else:
		if hex_ai.has_reached_destination(1.5):
			is_investigating = true
			investigate_timer = investigate_duration
			hex_ai.stop_moving()
			hex_ai.play_animation(investigate_anim, anim_blend)


func close() -> void:
	is_investigating = false
	distraction_point = Vector3.ZERO

