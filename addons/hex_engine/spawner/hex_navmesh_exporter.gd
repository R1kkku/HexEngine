@tool
class_name HexNavMeshExporter
extends RefCounted

## Utility to export NavigationMesh polygons and static obstacle boxes
## from Godot into a SpacetimeDB-compatible JSON file.
## This allows the SpacetimeDB server to do pathfinding and prevent
## mobs from walking through walls or trees!

const EXPORT_OBSTACLES_PATH = "res://level_obstacles_export.json"

static func export_level_obstacles(scene_root: Node) -> String:
	if not scene_root:
		push_error("HexNavMeshExporter: Invalid scene root!")
		return ""
	
	var obstacle_boxes: Array[Dictionary] = []
	_find_static_colliders_recursive(scene_root, obstacle_boxes)
	
	var payload = {
		"zone": str(scene_root.get_meta("hex_zone", scene_root.name)),
		"scene_name": scene_root.name,
		"exported_at_unix": Time.get_unix_time_from_system(),
		"obstacle_count": obstacle_boxes.size(),
		"obstacles": obstacle_boxes
	}
	
	var json_string = JSON.stringify(payload, "\t")
	var file = FileAccess.open(EXPORT_OBSTACLES_PATH, FileAccess.WRITE)
	if file:
		file.store_string(json_string)
		file.close()
		print("[HexEngine Nav Exporter] Successfully exported %d obstacles to '%s'!" % [obstacle_boxes.size(), EXPORT_OBSTACLES_PATH])
	
	return json_string


static func _find_static_colliders_recursive(node: Node, results: Array[Dictionary]) -> void:
	if node is StaticBody3D:
		var sb = node as StaticBody3D
		# Don't export the infinite ground floor
		if sb.name.to_lower() != "ground":
			for child in sb.get_children():
				if child is CollisionShape3D and child.shape is BoxShape3D:
					var box = child.shape as BoxShape3D
					var global_pos = child.global_position
					results.append({
						"name": sb.name,
						"min_x": global_pos.x - (box.size.x * 0.5),
						"max_x": global_pos.x + (box.size.x * 0.5),
						"min_z": global_pos.z - (box.size.z * 0.5),
						"max_z": global_pos.z + (box.size.z * 0.5),
						"height": box.size.y
					})
	
	for child in node.get_children():
		_find_static_colliders_recursive(child, results)

