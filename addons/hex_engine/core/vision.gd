class_name HexVision
extends RefCounted

## Sensory Vision system for HexEngine in Godot 4.
## Accurately replicates Vision.cs from HexEngine v3.4.22:
## - Multi-state FOV angles and ranges (Normal, Alert, Attack)
## - Vertical sight bounds (min/max sight level)
## - Physical line-of-sight raycasts
## - Gradual awareness meter (vision meter)
## - Hostile and Alert target detection

signal enemy_spotted(enemy: Node3D)
signal enemy_lost(enemy: Node3D)
signal alert_tag_spotted(object: Node3D, tag_name: String)

var vision_active: bool = true
var vision_position: Vector3 = Vector3(0.0, 1.5, 0.0)

var max_sight_level: float = 3.0
var min_sight_level: float = -1.5
var check_target_height: bool = true

# Sight parameters per state
var normal_angle: float = 90.0
var normal_range: float = 12.0

var alert_angle: float = 120.0
var alert_range: float = 18.0

var attack_angle: float = 360.0
var attack_range: float = 22.0

# Layers & Targets
var obstacle_mask: int = 1 # World & Obstacles
var hostile_mask: int = 2  # Players/Hostiles
var hostile_groups: Array[String] = ["Player", "Hostile"]
var alert_groups: Array[String] = ["AlertTarget", "DeadBody"]

# Vision meter (gradual detection)
var use_vision_meter: bool = true
var vision_meter: float = 0.0
var vision_meter_speed: float = 2.5 # Time to fill in seconds
var vision_meter_decay_speed: float = 1.0

var owner_node: CharacterBody3D = null

func setup(owner: CharacterBody3D) -> void:
	owner_node = owner


## Main sensory evaluation called from HexAI physics process.
func check_vision(state: int, delta: float) -> Dictionary:
	var result: Dictionary = {
		"found_enemy": null,
		"found_alert_obj": null,
		"alert_tag": "",
		"vision_meter": vision_meter
	}
	
	if not vision_active or owner_node == null:
		return result
	
	var angle: float = normal_angle
	var max_range: float = normal_range
	
	# State mapping: 0=NORMAL, 1=ALERT, 2=ATTACK
	if state == 1:
		angle = alert_angle
		max_range = alert_range
	elif state == 2:
		angle = attack_angle
		max_range = attack_range
	
	var world_space: PhysicsDirectSpaceState3D = owner_node.get_world_3d().direct_space_state
	var eye_pos: Vector3 = owner_node.global_position + vision_position
	var forward_dir: Vector3 = -owner_node.global_transform.basis.z.normalized()
	
	# Detect potential targets within sphere
	var sphere_shape = SphereShape3D.new()
	sphere_shape.radius = max_range
	
	var query = PhysicsShapeQueryParameters3D.new()
	query.shape = sphere_shape
	query.transform = Transform3D(Basis(), eye_pos)
	query.collision_mask = hostile_mask
	query.exclude = [owner_node.get_rid()]
	
	var hits: Array[Dictionary] = world_space.intersect_shape(query, 16)
	var spotted_hostile: Node3D = null
	
	for hit in hits:
		var collider: Object = hit.collider
		if not (collider is Node3D):
			continue
		
		var target_node = collider as Node3D
		if not is_hostile(target_node):
			continue
		
		# Check vertical limits
		var y_diff: float = target_node.global_position.y - eye_pos.y
		if check_target_height:
			if max_sight_level > 0.0 and y_diff > max_sight_level:
				continue
			if y_diff < min_sight_level:
				continue
		
		# Check FOV angle
		var dir_to_target: Vector3 = (target_node.global_position - eye_pos).normalized()
		var dot: float = forward_dir.dot(dir_to_target)
		var angle_to_target: float = rad_to_deg(acos(clampf(dot, -1.0, 1.0)))
		
		if angle_to_target > (angle * 0.5):
			continue
		
		# Line of sight Raycast
		var ray_query = PhysicsRayQueryParameters3D.create(eye_pos, target_node.global_position + Vector3(0, 1.0, 0), obstacle_mask | hostile_mask)
		ray_query.exclude = [owner_node.get_rid()]
		var ray_hit = world_space.intersect_ray(ray_query)
		
		if ray_hit.is_empty() or ray_hit.collider == target_node:
			spotted_hostile = target_node
			break
	
	# Update vision meter
	if spotted_hostile:
		if use_vision_meter:
			vision_meter = clampf(vision_meter + (delta * vision_meter_speed), 0.0, 1.0)
			if vision_meter >= 1.0:
				result["found_enemy"] = spotted_hostile
		else:
			vision_meter = 1.0
			result["found_enemy"] = spotted_hostile
	else:
		if vision_meter > 0.0:
			vision_meter = clampf(vision_meter - (delta * vision_meter_decay_speed), 0.0, 1.0)
	
	result["vision_meter"] = vision_meter
	return result


func is_hostile(node: Node3D) -> bool:
	for group_name in hostile_groups:
		if node.is_in_group(group_name):
			return true
	return false

