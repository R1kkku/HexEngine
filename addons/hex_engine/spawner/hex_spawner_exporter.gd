@tool
class_name HexSpawnerExporter
extends RefCounted

## Utility tool to export HexMobSpawner3D nodes from the Godot scene
## into a SpacetimeDB-compatible JSON payload or CLI command.

const EXPORT_FILE_PATH = "res://mob_spawns_export.json"

## Scans the scene root, gathers all spawners, and writes the JSON export.
static func export_spawners_from_scene(scene_root: Node) -> String:
	if not scene_root:
		push_error("HexSpawnerExporter: Invalid scene root!")
		return ""
	
	var spawners: Array[HexMobSpawner3D] = []
	_find_spawners_recursive(scene_root, spawners)
	
	if spawners.is_empty():
		push_warning("HexSpawnerExporter: No HexMobSpawner3D nodes found in scene '%s'!" % scene_root.name)
		return ""
	
	var export_data: Array[Dictionary] = []
	var spawner_id: int = 1
	for spawner in spawners:
		export_data.append(spawner.to_spawner_data(spawner_id))
		spawner_id += 1
	
	var payload = {
		"zone": zone_of(scene_root),
		"scene_name": scene_root.name,
		"exported_at_unix": Time.get_unix_time_from_system(),
		"spawners_count": export_data.size(),
		"spawners": export_data
	}
	
	var json_string = JSON.stringify(payload, "\t")
	
	# Save file
	var file = FileAccess.open(EXPORT_FILE_PATH, FileAccess.WRITE)
	if file:
		file.store_string(json_string)
		file.close()
		print("[HexEngine Exporter] Successfully exported %d spawners to '%s'!" % [export_data.size(), EXPORT_FILE_PATH])
	else:
		push_error("[HexEngine Exporter] Failed to open export path: " + EXPORT_FILE_PATH)
	
	return json_string


static func _find_spawners_recursive(node: Node, results: Array[HexMobSpawner3D]) -> void:
	if node is HexMobSpawner3D:
		results.append(node as HexMobSpawner3D)
	
	for child in node.get_children():
		_find_spawners_recursive(child, results)


## The zone a scene's spawns / obstacles belong to: the scene root's "hex_zone" meta, else its name.
static func zone_of(scene_root: Node) -> String:
	return str(scene_root.get_meta("hex_zone", scene_root.name))


## Returns the SpacetimeDB CLI command that imports the export (run it as the database owner or a hex admin).
static func get_spacetimedb_cli_command(database_name: String = "mmo_server", zone: String = "") -> String:
	return "spacetime call %s hex_import_spawns '\"%s\"' \"$(jq -Rs . mob_spawns_export.json)\"" % [database_name, zone]

