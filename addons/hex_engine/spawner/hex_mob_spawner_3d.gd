@tool
class_name HexMobSpawner3D
extends Node3D

## Visual In-Editor 3D Mob & Boss Spawner Node for Godot 4.
## Place this node in your 3D level to define spawn locations, regular mobs,
## or epic World Bosses with custom movesets, animations, HP, and enrage phases!
##
## Use "Export Spawners to SpacetimeDB" in the Project > Tools menu to push
## all configurations to SpacetimeDB.

const HexBossSkill = preload("res://addons/hex_engine/core/hex_boss_skill.gd")
const HexEnragePhase = preload("res://addons/hex_engine/core/hex_enrage_phase.gd")

@export_group("Mob Definition")
## Unique ID matching the SpacetimeDB MobDefinition (e.g. 'goblin_warrior', 'boss_dragon_warlord')
@export var mob_type_id: String = "goblin_warrior":
	set(val):
		mob_type_id = val
		update_gizmos()

## Whether this spawner spawns a World Boss with custom movesets!
@export var is_boss: bool = false:
	set(val):
		is_boss = val
		if is_boss and custom_max_hp == 100:
			custom_max_hp = 5000
		update_gizmos()

## Custom Hit Points for this mob or boss (e.g. 100 for goblin, 15000 for Raid Boss)
@export var custom_max_hp: int = 100

## Base damage dealt per basic attack
@export var custom_attack_damage: int = 25

## Base attack cooldown in seconds
@export var attack_cooldown_seconds: float = 2.0

## Number of mobs managed by this spawner area
@export_range(1, 20) var spawn_count: int = 1:
	set(val):
		spawn_count = val
		update_gizmos()

## Seconds after mob/boss death before respawning on the server
@export var respawn_seconds: float = 30.0

@export_group("Custom Boss Moveset & Animations")
## Designer-defined list of skills, animations, damage, AoE radii, and telegraph colors!
@export var moveset: Array[HexBossSkill] = []

@export_group("Custom Enrage Phases")
## Multiple enrage phases triggered at specific HP % (e.g. Phase 1 at 75%, Phase 2 at 50%, Phase 3 at 20%)
@export var enrage_phases: Array[HexEnragePhase] = []

@export_group("Area & Patrol")
## Spawn & random wander radius
@export_range(1.0, 50.0, 0.5) var spawn_radius: float = 8.0:
	set(val):
		spawn_radius = val
		update_gizmos()

## Waypoints for patrol. If empty, any child Marker3D nodes will be auto-collected!
@export var custom_waypoints: Array<Vector3> = []:
	set(val):
		custom_waypoints = val
		update_gizmos()

## Whether mobs should loop their patrol waypoints
@export var loop_patrol: bool = true

@export_group("Editor Visuals")
@export var gizmo_color: Color = Color(0.2, 0.8, 1.0, 0.8)
@export var show_gizmo_in_game: bool = false

func _ready() -> void:
	if not Engine.is_editor_hint() and not show_gizmo_in_game:
		for child in get_children():
			if child is MeshInstance3D and child.name.begins_with("GizmoDebug"):
				child.visible = false
	
	# Populate default moveset if none provided for a boss
	if is_boss and moveset.is_empty():
		_init_default_boss_moveset()


func _init_default_boss_moveset() -> void:
	var slam = HexBossSkill.new()
	slam.skill_id = "ground_slam"
	slam.display_name = "Ground Slam"
	slam.anim_name = "ground_slam"
	slam.damage = 80
	slam.aoe_radius = 6.0
	slam.cooldown_seconds = 5.0
	slam.telegraph_color = Color(1.0, 0.2, 0.1, 0.7)
	moveset.append(slam)
	
	var breath = HexBossSkill.new()
	breath.skill_id = "fire_breath"
	breath.display_name = "Fire Breath"
	breath.anim_name = "fire_breath"
	breath.damage = 110
	breath.aoe_radius = 8.0
	breath.cooldown_seconds = 8.0
	breath.telegraph_color = Color(1.0, 0.6, 0.1, 0.7)
	moveset.append(breath)
	
	var spin = HexBossSkill.new()
	spin.skill_id = "whirlwind"
	spin.display_name = "Whirlwind"
	spin.anim_name = "whirlwind"
	spin.damage = 60
	spin.aoe_radius = 10.0
	spin.cooldown_seconds = 10.0
	spin.telegraph_color = Color(0.8, 0.2, 0.9, 0.7)
	moveset.append(spin)
	
	# Default Enrage Phases (Phase 1 at 50%, Phase 2 at 20%)
	if enrage_phases.is_empty():
		var phase1 = HexEnragePhase.new()
		phase1.phase_index = 1
		phase1.phase_name = "Phase 2: Blazing Fury"
		phase1.hp_percent_trigger = 50
		phase1.transition_anim = "enrage"
		phase1.attack_speed_bonus_percent = 30
		phase1.damage_bonus_percent = 25
		enrage_phases.append(phase1)
		
		var phase2 = HexEnragePhase.new()
		phase2.phase_index = 2
		phase2.phase_name = "Phase 3: Final Frenzy"
		phase2.hp_percent_trigger = 20
		phase2.transition_anim = "enrage"
		phase2.attack_speed_bonus_percent = 60
		phase2.damage_bonus_percent = 50
		enrage_phases.append(phase2)


## Collects all effective waypoints in global coordinates.
func get_effective_waypoints() -> Array[Vector3]:
	var result: Array[Vector3] = []
	
	if not custom_waypoints.is_empty():
		for wp in custom_waypoints:
			result.append(global_position + wp)
		return result
	
	# Auto-collect child Marker3D nodes
	for child in get_children():
		if child is Marker3D or (child is Node3D and child.name.to_lower().contains("waypoint")):
			result.append(child.global_position)
	
	if result.is_empty():
		result.append(global_position)
	
	return result


## Serializes this spawner's data into a Dictionary for SpacetimeDB JSON export.
func to_spawner_data(spawner_index: int) -> Dictionary:
	var wps: Array[Dictionary] = []
	for p in get_effective_waypoints():
		wps.append({
			"x": p.x,
			"y": p.y,
			"z": p.z
		})
	
	var moveset_data: Array[Dictionary] = []
	for move in moveset:
		if move and move is HexBossSkill:
			moveset_data.append(move.to_dict())
	
	var enrage_data: Array[Dictionary] = []
	for phase in enrage_phases:
		if phase and phase is HexEnragePhase:
			enrage_data.append(phase.to_dict())
	
	return {
		"spawner_id": spawner_index,
		"mob_type_id": mob_type_id,
		"custom_max_hp": custom_max_hp,
		"custom_attack_damage": custom_attack_damage,
		"attack_cooldown_ms": int(attack_cooldown_seconds * 1000.0),
		"spawn_count": spawn_count,
		"respawn_seconds": respawn_seconds,
		"spawn_radius": spawn_radius,
		"position": {
			"x": global_position.x,
			"y": global_position.y,
			"z": global_position.z
		},
		"loop_patrol": loop_patrol,
		"waypoints": wps,
		"is_boss": is_boss,
		"moveset": moveset_data,
		"enrage_phases": enrage_data
	}


func update_gizmos() -> void:
	if not Engine.is_editor_hint():
		return
	
	var debug_node = get_node_or_null("GizmoDebugMesh")
	if not debug_node:
		var mi = MeshInstance3D.new()
		mi.name = "GizmoDebugMesh"
		add_child(mi)
		debug_node = mi
	
	var imm_mesh = ImmediateMesh.new()
	debug_node.mesh = imm_mesh
	
	imm_mesh.clear_surfaces()
	imm_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	
	# Draw Circle for Spawn Radius (Gold for Boss, Cyan for normal)
	var segments = 32
	for i in range(segments):
		var theta1 = (float(i) / segments) * TAU
		var theta2 = (float(i + 1) / segments) * TAU
		var p1 = Vector3(cos(theta1) * spawn_radius, 0.1, sin(theta1) * spawn_radius)
		var p2 = Vector3(cos(theta2) * spawn_radius, 0.1, sin(theta2) * spawn_radius)
		imm_mesh.surface_add_vertex(p1)
		imm_mesh.surface_add_vertex(p2)
	
	# Draw Waypoint Lines
	var wps = get_effective_waypoints()
	if wps.size() > 1:
		for i in range(wps.size()):
			var wp1_local = to_local(wps[i])
			var wp2_local = to_local(wps[(i + 1) % wps.size()]) if loop_patrol else (to_local(wps[i + 1]) if i + 1 < wps.size() else wp1_local)
			if wp1_local != wp2_local:
				imm_mesh.surface_add_vertex(wp1_local + Vector3(0, 0.2, 0))
				imm_mesh.surface_add_vertex(wp2_local + Vector3(0, 0.2, 0))
	
	imm_mesh.surface_end()
