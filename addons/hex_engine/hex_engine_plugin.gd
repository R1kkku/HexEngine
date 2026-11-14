@tool
extends EditorPlugin

const HexAI = preload("res://addons/hex_engine/core/hex_ai.gd")
const HexMobSpawner3D = preload("res://addons/hex_engine/spawner/hex_mob_spawner_3d.gd")
const HexDistraction = preload("res://addons/hex_engine/additives/hex_distraction.gd")
const HexEnemyManager = preload("res://addons/hex_engine/core/enemy_manager.gd")
const HexClientMob = preload("res://addons/hex_engine/networking/hex_client_mob.gd")
const HexBossSkill = preload("res://addons/hex_engine/core/hex_boss_skill.gd")
const HexEnragePhase = preload("res://addons/hex_engine/core/hex_enrage_phase.gd")
const HexSpawnerExporter = preload("res://addons/hex_engine/spawner/hex_spawner_exporter.gd")
const HexNavMeshExporter = preload("res://addons/hex_engine/spawner/hex_navmesh_exporter.gd")

func _enter_tree() -> void:
	# Add custom types to Godot Create Node & Resource dialogs
	add_custom_type("HexAI", "CharacterBody3D", HexAI, null)
	add_custom_type("HexMobSpawner3D", "Node3D", HexMobSpawner3D, null)
	add_custom_type("HexDistraction", "Node3D", HexDistraction, null)
	add_custom_type("HexEnemyManager", "Node", HexEnemyManager, null)
	add_custom_type("HexClientMob", "CharacterBody3D", HexClientMob, null)
	add_custom_type("HexBossSkill", "Resource", HexBossSkill, null)
	add_custom_type("HexEnragePhase", "Resource", HexEnragePhase, null)

	# Add Tool Menu Items
	add_tool_menu_item("Export Spawners to SpacetimeDB", Callable(self, "_on_export_spawners_clicked"))
	add_tool_menu_item("Export Level Obstacles to SpacetimeDB", Callable(self, "_on_export_obstacles_clicked"))


func _exit_tree() -> void:
	remove_custom_type("HexAI")
	remove_custom_type("HexMobSpawner3D")
	remove_custom_type("HexDistraction")
	remove_custom_type("HexEnemyManager")
	remove_custom_type("HexClientMob")
	remove_custom_type("HexBossSkill")
	remove_custom_type("HexEnragePhase")
	remove_tool_menu_item("Export Spawners to SpacetimeDB")
	remove_tool_menu_item("Export Level Obstacles to SpacetimeDB")


func _on_export_spawners_clicked() -> void:
	var current_scene = EditorInterface.get_edited_scene_root()
	if not current_scene:
		push_warning("HexEngine: No scene currently open to export spawners from!")
		return
	
	HexSpawnerExporter.export_spawners_from_scene(current_scene)


func _on_export_obstacles_clicked() -> void:
	var current_scene = EditorInterface.get_edited_scene_root()
	if not current_scene:
		push_warning("HexEngine: No scene currently open to export obstacles from!")
		return
	
	HexNavMeshExporter.export_level_obstacles(current_scene)
