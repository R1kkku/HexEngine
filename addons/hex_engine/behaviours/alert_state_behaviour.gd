class_name AlertStateBehaviour
extends HexBehaviour

## Alert State Behaviour: Heightened Awareness and Search.
## Replicates AlertStateBehaviour.cs from HexEngine v3.4.22.

@export_group("Movement")
@export var move_speed: float = 3.5
@export var turn_speed: float = 6.0

@export_group("Animations")
@export var idle_anims: Array[String] = ["alert_idle", "look_around"]
@export var move_anim: String = "alert_walk"
@export var anim_blend: float = 0.25

@export_group("Timers")
@export var idle_time_range: Vector2 = Vector2(1.5, 3.5)
@export var return_to_normal: bool = true
@export var time_to_return_normal: float = 8.0

var is_idle: bool = false
var idle_timer: float = 0.0
var return_timer: float = 0.0
var current_target_point: Vector3 = Vector3.ZERO

func open() -> void:
	is_idle = false
	idle_timer = 0.0
	return_timer = time_to_return_normal
	if hex_ai and hex_ai.waypoints:
		current_target_point = hex_ai.waypoints.get_current_waypoint()
		hex_ai.move_to(current_target_point, move_speed)
		hex_ai.play_animation(move_anim, anim_blend)


func main(delta: float) -> void:
	if not hex_ai:
		return
	
	# Countdown returning to normal state
	if return_to_normal:
		return_timer -= delta
		if return_timer <= 0.0:
			hex_ai.change_state(HexAI.State.NORMAL)
			return
	
	if is_idle:
		idle_timer -= delta
		if idle_timer <= 0.0:
			is_idle = false
			current_target_point = hex_ai.waypoints.advance_waypoint()
			hex_ai.move_to(current_target_point, move_speed)
			hex_ai.play_animation(move_anim, anim_blend)
	else:
		if hex_ai.has_reached_destination(1.2):
			is_idle = true
			idle_timer = randf_range(idle_time_range.x, idle_time_range.y)
			hex_ai.stop_moving()
			
			var chosen_idle = idle_anims[randi() % idle_anims.size()] if not idle_anims.is_empty() else "alert_idle"
			hex_ai.play_animation(chosen_idle, anim_blend)


func close() -> void:
	is_idle = false

