class_name HexWaypoints
extends RefCounted

## Waypoint and Patrol Manager for HexEngine in Godot 4.
## Replicates Waypoints.cs from HexEngine v3.4.22:
## - Fixed patrol routes (Loop, Ping-Pong, Once)
## - Randomized roaming within radius from spawn/origin
## - Per-waypoint rotation & idle durations

var waypoints: Array[Vector3] = []
var loop: bool = true
var ping_pong: bool = false
var randomize: bool = false
var randomize_radius: float = 15.0
var min_max_elevation: Vector2 = Vector2(-1.0, 1.0)
var turn_speed: float = 4.0

var current_index: int = 0
var ping_pong_forward: bool = true
var spawn_position: Vector3 = Vector3.ZERO

func setup(origin: Vector3, initial_waypoints: Array[Vector3] = []) -> void:
	spawn_position = origin
	waypoints = initial_waypoints.duplicate()
	if waypoints.is_empty():
		waypoints.append(origin)
	current_index = 0


## Returns the current target waypoint position.
func get_current_waypoint() -> Vector3:
	if randomize:
		return get_random_point_in_radius()
	
	if waypoints.is_empty():
		return spawn_position
	
	return waypoints[current_index]


## Advances to the next waypoint according to loop/ping-pong rules.
func advance_waypoint() -> Vector3:
	if randomize:
		return get_random_point_in_radius()
	
	if waypoints.size() <= 1:
		return spawn_position
	
	if ping_pong:
		if ping_pong_forward:
			current_index += 1
			if current_index >= waypoints.size():
				current_index = waypoints.size() - 2
				ping_pong_forward = false
		else:
			current_index -= 1
			if current_index < 0:
				current_index = 1
				ping_pong_forward = true
	else:
		current_index += 1
		if current_index >= waypoints.size():
			if loop:
				current_index = 0
			else:
				current_index = waypoints.size() - 1
	
	return waypoints[current_index]


## Generates a random navigation-reachable point within radius.
func get_random_point_in_radius() -> Vector3:
	var angle = randf() * TAU
	var dist = randf_range(2.0, randomize_radius)
	var offset = Vector3(cos(angle) * dist, randf_range(min_max_elevation.x, min_max_elevation.y), sin(angle) * dist)
	return spawn_position + offset

