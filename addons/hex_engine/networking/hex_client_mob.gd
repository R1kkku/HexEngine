class_name HexClientMob
extends CharacterBody3D

## Client-side Visual Puppet for an Authoritative SpacetimeDB Mob & Boss.
## Receives position, rotation, state, and actions from SpacetimeDB.
## Performs smooth dead reckoning / interpolation (60+ FPS) between server ticks.
##
## Dynamic Designer Support:
## - Plays ANY developer-chosen animation name directly from AnimationPlayer.
## - Spawns custom-radius telegraph warning rings for any AoE move.
## - Supports multiple enrage phases, dynamic color shifts, and floating combat text.
## - Cardboard Impostor LOD (30m - 65m) & Render Culling (> 65m).

@export var mob_entity_id: int = 0
@export var mob_type_id: String = "goblin_warrior"
@export var is_boss: bool = false
@export var interpolation_speed: float = 12.0
@export var rotation_speed: float = 10.0

@export_group("Optimization & Cardboard LOD")
@export var enable_client_culling: bool = true
@export var cardboard_impostor_distance: float = 30.0
@export var max_render_cull_distance: float = 75.0

@export_group("Visual References")
@export var anim_player: AnimationPlayer = null
@export var model_3d_root: Node3D = null
@export var cardboard_sprite: Sprite3D = null

# Network State Targets
var target_position: Vector3 = Vector3.ZERO
var target_rotation_y: float = 0.0
var server_state: int = 0
var current_hp: int = 100
var max_hp: int = 100
var is_dead: bool = false
var enrage_phase: int = 0

# Visual Overhead UI
var health_bar_label: Label3D = null
var is_culled: bool = false
var is_cardboard: bool = false
var camera_ref: Camera3D = null

func _ready() -> void:
	add_to_group("ClientMob")
	if is_boss or mob_type_id.begins_with("boss"):
		is_boss = true
		scale = Vector3(1.8, 1.8, 1.8)
	
	target_position = global_position
	target_rotation_y = rotation.y
	
	if not anim_player:
		anim_player = get_node_or_null("AnimationPlayer")
	
	if not model_3d_root:
		model_3d_root = get_node_or_null("MeshInstance3D")
	
	_create_overhead_ui()
	_create_cardboard_impostor()


func _create_overhead_ui() -> void:
	health_bar_label = Label3D.new()
	health_bar_label.name = "HealthBarLabel"
	health_bar_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	health_bar_label.position = Vector3(0, 2.6 if is_boss else 2.2, 0)
	health_bar_label.font_size = 38 if is_boss else 28
	health_bar_label.outline_size = 8
	health_bar_label.modulate = Color(1.0, 0.8, 0.1) if is_boss else Color(1.0, 0.25, 0.25)
	health_bar_label.text = "%s%s [%d / %d]" % ["[BOSS] " if is_boss else "", mob_type_id.capitalize(), current_hp, max_hp]
	add_child(health_bar_label)


func _create_cardboard_impostor() -> void:
	if not cardboard_sprite:
		cardboard_sprite = Sprite3D.new()
		cardboard_sprite.name = "CardboardImpostor"
		cardboard_sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		cardboard_sprite.position = Vector3(0, 1.2 if is_boss else 0.9, 0)
		cardboard_sprite.pixel_size = 0.02 if is_boss else 0.015
		cardboard_sprite.visible = false
		
		var img = Image.create(64, 128, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.9, 0.1, 0.1, 0.95) if is_boss else Color(0.8, 0.3, 0.2, 0.95))
		var tex = ImageTexture.create_from_image(img)
		cardboard_sprite.texture = tex
		add_child(cardboard_sprite)


func _process(delta: float) -> void:
	if is_dead:
		return
	
	if enable_client_culling and not is_boss:
		_update_culling_and_cardboard_lod()
		if is_culled:
			return
	
	# Smoothly interpolate position (Dead Reckoning)
	global_position = global_position.lerp(target_position, clampf(interpolation_speed * delta, 0.0, 1.0))
	
	# Smoothly interpolate Y rotation
	if not is_cardboard:
		rotation.y = lerp_angle(rotation.y, target_rotation_y, clampf(rotation_speed * delta, 0.0, 1.0))


func _update_culling_and_cardboard_lod() -> void:
	if not camera_ref or not is_instance_valid(camera_ref):
		camera_ref = get_viewport().get_camera_3d()
		if not camera_ref:
			return
	
	var dist_to_cam = camera_ref.global_position.distance_to(global_position)
	
	if dist_to_cam > max_render_cull_distance:
		if not is_culled:
			is_culled = true
			visible = false
		return
	else:
		if is_culled:
			is_culled = false
			visible = true
	
	if dist_to_cam > cardboard_impostor_distance:
		if not is_cardboard:
			is_cardboard = true
			if model_3d_root:
				model_3d_root.visible = false
			if cardboard_sprite:
				cardboard_sprite.visible = true
			if health_bar_label:
				health_bar_label.visible = false
	else:
		if is_cardboard:
			is_cardboard = false
			if model_3d_root:
				model_3d_root.visible = true
			if cardboard_sprite:
				cardboard_sprite.visible = false
			if health_bar_label:
				health_bar_label.visible = true


## Called by SpacetimeDB bridge when a MobEntity row is updated.
func update_from_server(new_pos: Vector3, new_rot_y: float, new_state: int, hp: int) -> void:
	target_position = new_pos
	target_rotation_y = new_rot_y
	current_hp = hp
	
	if health_bar_label:
		var prefix = ""
		if is_boss:
			prefix = "[PHASE %d BOSS] " % (enrage_phase + 1) if enrage_phase > 0 else "[BOSS] "
		health_bar_label.text = "%s%s [%d / %d]" % [prefix, mob_type_id.capitalize(), current_hp, max_hp]
	
	if server_state != new_state:
		_on_server_state_changed(server_state, new_state)
		server_state = new_state


func _on_server_state_changed(_old_state: int, new_state: int) -> void:
	if is_cardboard or is_culled:
		return
		
	match new_state:
		0: # Normal
			_play_animation("walk" if (global_position.distance_to(target_position) > 0.1) else "idle")
		1: # Alert
			_play_animation("alert_walk" if (global_position.distance_to(target_position) > 0.1) else "alert_idle")
		2: # Attack
			_play_animation("run" if (global_position.distance_to(target_position) > 0.2) else "combat_idle")
		3: # Distracted
			_play_animation("look_around")
		4: # Hit
			_play_animation("hit", 0.05)
		5: # Death
			is_dead = true
			if health_bar_label:
				health_bar_label.visible = false
			_play_animation("death", 0.1)


## Plays ANY developer-defined skill animation or enrage phase from the server!
func handle_server_action(action_type: String, _target_id: int, damage: int, aoe_radius: float = 0.0) -> void:
	if action_type == "death":
		is_dead = true
		if health_bar_label:
			health_bar_label.visible = false
		_play_animation("death", 0.1)
		return
	elif action_type == "hit":
		_play_animation("hit", 0.05)
		_spawn_floating_damage_number(damage)
		return
	elif action_type == "enrage":
		enrage_phase += 1
		_spawn_enrage_flash()
		_play_animation(action_type, 0.15)
		return
	
	# Spawn AoE Telegraph Ring if skill has an AoE radius!
	if aoe_radius > 0.0:
		_spawn_telegraph_ring(aoe_radius, Color(1.0, 0.3, 0.1, 0.65))
	
	# Play the EXACT developer-chosen animation name!
	_play_animation(action_type, 0.1)


func _spawn_telegraph_ring(radius: float, color: Color) -> void:
	var ring = MeshInstance3D.new()
	var torus = TorusMesh.new()
	torus.inner_radius = radius - 0.4
	torus.outer_radius = radius
	var mat = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	torus.material = mat
	ring.mesh = torus
	ring.position = Vector3(0, 0.1, 0)
	add_child(ring)
	
	var tween = create_tween()
	tween.tween_property(mat, "albedo_color:a", 0.0, 1.2)
	tween.tween_callback(ring.queue_free)


func _spawn_enrage_flash() -> void:
	if health_bar_label:
		health_bar_label.modulate = Color(1.0, 0.15, 0.15)
	print("[BOSS] %s transitioned to Phase %d!" % [name, enrage_phase + 1])


func _spawn_floating_damage_number(damage_amt: int) -> void:
	if is_culled:
		return
		
	var float_label = Label3D.new()
	float_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	float_label.font_size = 42 if is_boss else 36
	float_label.outline_size = 8
	float_label.modulate = Color(1.0, 0.9, 0.1)
	float_label.text = "-%d" % damage_amt
	float_label.position = Vector3(randf_range(-0.5, 0.5), 2.8 if is_boss else 2.4, randf_range(-0.5, 0.5))
	add_child(float_label)
	
	var tween = create_tween()
	tween.tween_property(float_label, "position:y", float_label.position.y + 1.4, 0.9)
	tween.parallel().tween_property(float_label, "modulate:a", 0.0, 0.9)
	tween.tween_callback(float_label.queue_free)


func _play_animation(anim_name: String, blend_time: float = 0.2) -> void:
	if anim_player:
		if anim_player.has_animation(anim_name):
			anim_player.play(anim_name, blend_time)
		elif anim_player.has_animation("attack_1"):
			anim_player.play("attack_1", blend_time)
