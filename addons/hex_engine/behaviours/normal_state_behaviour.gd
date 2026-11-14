class_name NormalStateBehaviour
extends HexBehaviour

## Normal State Behaviour: Idle and Waypoints Patrol.
## Replicates NormalStateBehaviour.cs from HexEngine v3.4.22.

@export_group("Movement")
@export var move_speed: float = 3.0
@export var turn_speed: float = 4.0

@export_group("Animations")
@export var idle_anims: Array[String] = ["idle"]
@export var move_anim: String = "walk"
@export var anim_blend: float = 0.25

@export_group("Idle Timers")
@export var idle_time_range: Vector2 = Vector2(2.0, 5.0)

var is_idle: bool = false
var idle_timer: float = 0.0
var current_target_point: Vector3 = Vector3.ZERO

func open() -> void:
	is_idle = false
	idle_timer = 0.0
	if hex_ai and hex_ai.waypoints:
		current_target_point = hex_ai.waypoints.get_current_waypoint()
		hex_ai.move_to(current_target_point, move_speed)
		hex_ai.play_animation(move_anim, anim_blend)


func main(delta: float) -> void:
	if not hex_ai:
		return
	
	if is_idle:
		idle_timer -= delta
		if idle_timer <= 0.0:
			# Finished idle, advance to next waypoint
			is_idle = false
			current_target_point = hex_ai.waypoints.advance_waypoint()
			hex_ai.move_to(current_target_point, move_speed)
			hex_ai.play_animation(move_anim, anim_blend)
	else:
		# Moving towards waypoint
		if hex_ai.has_reached_destination(1.2):
			# Reached waypoint, start idle
			is_idle = true
			idle_timer = randf_range(idle_time_range.x, idle_time_range.y)
			hex_ai.stop_moving()
			
			var chosen_idle = idle_anims[randi() % idle_anims.size()] if not idle_anims.is_empty() else "idle"
			hex_ai.play_animation(chosen_idle, anim_blend)


func close() -> void:
	is_idle = false

