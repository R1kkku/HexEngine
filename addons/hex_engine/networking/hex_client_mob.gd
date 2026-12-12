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

## Same order as the server's `MobState` (hex/mod.rs).
enum MobState { NORMAL, ALERT, SURPRISED, ATTACK, DISTRACTED, HIT, FLEE, RETURN, DEATH }
const STATE_NAMES: Array[String] = ["normal", "alert", "surprised", "attack", "distracted", "hit", "flee", "returning", "death"]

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

@export_group("Ground")
## The server moves mobs on a flat plane (its own height); the puppet stands on the client's floor instead
## (ray down at its spot, physics layers `ground_mask`, searched `ground_probe_up` above / `ground_probe_down` below).
@export var snap_to_ground: bool = true
@export_flags_3d_physics var ground_mask: int = 1
@export var ground_probe_up: float = 2.0
@export var ground_probe_down: float = 6.0

@export_group("Locomotion")
## Ground speed (m/s) the walk / run clips were made for: playback is scaled to the mob's real speed (0 = never scale).
@export var walk_anim_speed: float = 0.0
@export var run_anim_speed: float = 0.0
## Above this speed the run clip is used, below it walk (and idle under idle_below).
@export var run_above: float = 1.6
@export var idle_below: float = 0.15
@export var loco_blend: float = 0.25

## Looping clips chosen every frame from the state + the puppet's speed. Anything else (attack, hit, surprised,
## death, enrage ...) is a one-shot: it plays to its end, then locomotion takes over again (death holds).
@export_group("Combat Animation")
## A plain "attack" cue picks one of these at random (never the same twice in a row); empty = play "attack".
@export var attack_variants: PackedStringArray = PackedStringArray()
## Clip -> seconds into it where the blow lands. The clip is sped up / slowed so that moment meets the server's
## damage (the cue's `windup`), and it may hand over to walking / running `attack_recover` s after it.
@export var strike_times: Dictionary = {}
@export var attack_recover: float = 0.35
## One-shot clip -> longest time (s) it may hold the body before idle / walk / run take over (long hit reactions).
@export var oneshot_max: Dictionary = {}

const LOCO_CLIPS := ["idle", "walk", "run", "alert_idle", "alert_walk", "combat_idle", "look_around"]
var _speed := 0.0
var _last_pos := Vector3.ZERO
## Movement: the server moves a mob the same distance every AI tick, so the puppet walks at that steady speed
## (distance per update / server_tick) toward the newest position, speeding up or slowing a little to keep about
## `follow_ticks` ticks behind. A lerp toward each 10 Hz update (or timing by packet arrival) surges and stalls,
## and the feet slide.
@export var server_tick: float = 0.1
@export var follow_ticks: float = 2.0
## Farther than this from the server position = teleport (respawn, lag spike).
@export var snap_distance: float = 4.0
var _move_speed := 0.0       ## server speed estimate (m/s)
var _last_update_ms := 0
var _ground_y := NAN
var _oneshot_free_at := 0.0     ## time (s) after which locomotion may cut the playing one-shot
var _oneshot_need_move := false ## ... only if the mob is moving (attack recoveries)
var _attack_busy_until := 0.0   ## no flinch / hit reaction over a swing until it has landed
var _last_variant := ""

# Network State Targets
var target_position: Vector3 = Vector3.ZERO
var target_rotation_y: float = 0.0
var server_state: int = 0
var current_hp: float = 100.0
var max_hp: float = 100.0
## who the mob is fighting (identity bytes, empty = nobody)
var target_identity: PackedByteArray = PackedByteArray()
var is_dead: bool = false
var enrage_phase: int = 0
## Shown name (the host sets it from mob_definition.name); empty = mob_type_id capitalised.
var display_name: String = ""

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
	health_bar_label.text = "%s%s [%d / %d]" % ["[BOSS] " if is_boss else "", mob_type_id.capitalize(), ceili(current_hp), ceili(max_hp)]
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
	var seg_speed := _follow(delta)
	if snap_to_ground:
		_stand_on_ground(delta)
	_speed = lerpf(_speed, seg_speed, clampf(25.0 * delta, 0.0, 1.0))
	_last_pos = global_position
	_update_locomotion()
	
	# Smoothly interpolate Y rotation
	if not is_cardboard:
		rotation.y = lerp_angle(rotation.y, target_rotation_y, clampf(rotation_speed * delta, 0.0, 1.0))


## Moves toward the newest server position at the estimated server speed; returns the speed the feet should show.
func _follow(delta: float) -> float:
	var to := target_position - global_position
	to.y = 0.0
	var dist := to.length()
	if dist > snap_distance:
		global_position = Vector3(target_position.x, global_position.y, target_position.z)
		return 0.0
	# no update for a few ticks = the server stopped it
	if Time.get_ticks_msec() - _last_update_ms > int(server_tick * 2500.0):
		_move_speed = move_toward(_move_speed, 0.0, 4.0 * delta)
	if dist < 0.005:
		return 0.0
	var lag := maxf(_move_speed * server_tick * follow_ticks, 0.02)
	var spd := maxf(_move_speed, 0.3) * clampf(dist / lag, 0.8, 1.25) if _move_speed > 0.01 else maxf(dist * 4.0, 0.3)
	var d := minf(spd * delta, dist)
	global_position += to / dist * d
	return d / maxf(delta, 0.0001)


func _stand_on_ground(delta: float) -> void:
	var p := global_position
	var top := Vector3(p.x, maxf(p.y, target_position.y) + ground_probe_up, p.z)
	var q := PhysicsRayQueryParameters3D.create(top, top + Vector3.DOWN * (ground_probe_up + ground_probe_down), ground_mask)
	var ex: Array[RID] = [get_rid()]
	var hit := {}
	for _i in 4:                                  # stand on the ground, not on a player / mob in the way
		q.exclude = ex
		hit = get_world_3d().direct_space_state.intersect_ray(q)
		if hit.is_empty() or not (hit.collider is CharacterBody3D or hit.collider is PhysicalBone3D):
			break
		ex.append(hit.rid)
		hit = {}
	if hit.is_empty():
		_ground_y = NAN
		return
	var gy: float = (hit.position as Vector3).y
	_ground_y = gy if is_nan(_ground_y) else lerpf(_ground_y, gy, clampf(15.0 * delta, 0.0, 1.0))
	global_position.y = _ground_y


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


## Puts the puppet at a server position at once (first row / respawn), no interpolation.
func snap_to(pos: Vector3, rot_y: float) -> void:
	global_position = pos
	_move_speed = 0.0
	_last_update_ms = 0
	_ground_y = NAN
	_last_pos = pos
	_speed = 0.0
	rotation.y = rot_y
	target_position = pos
	target_rotation_y = rot_y


## Called by HexMobSync for every mob_entity row update.
func update_from_server(new_pos: Vector3, new_rot_y: float, new_state: int, hp: float) -> void:
	# a respawn teleports home: don't slide across the map
	if server_state == MobState.DEATH and new_state != MobState.DEATH:
		snap_to(new_pos, new_rot_y)
	var step := new_pos - target_position
	step.y = 0.0
	if step.length() > 0.0005:
		var now_ms := Time.get_ticks_msec()
		var ticks := clampf(roundf((now_ms - _last_update_ms) / (server_tick * 1000.0)), 1.0, 3.0) if _last_update_ms > 0 else 1.0
		var v := step.length() / (server_tick * ticks)
		_move_speed = v if _move_speed <= 0.01 else lerpf(_move_speed, v, 0.5)
		_last_update_ms = now_ms
	target_position = new_pos
	target_rotation_y = new_rot_y
	current_hp = hp
	
	if health_bar_label:
		var prefix = ""
		if is_boss:
			prefix = "[PHASE %d BOSS] " % (enrage_phase + 1) if enrage_phase > 0 else "[BOSS] "
		health_bar_label.text = "%s%s [%d / %d]" % [prefix, display_name if display_name != "" else mob_type_id.capitalize(), ceili(current_hp), ceili(max_hp)]
	
	if server_state != new_state:
		var old := server_state
		server_state = new_state
		_on_server_state_changed(old, new_state)


func _on_server_state_changed(_old_state: int, new_state: int) -> void:
	is_dead = new_state == MobState.DEATH
	if health_bar_label:
		health_bar_label.visible = not is_dead and not is_cardboard
	if is_cardboard or is_culled:
		return
	match new_state:
		MobState.SURPRISED:
			_play_animation("surprised", 0.1)
		MobState.HIT:
			if Time.get_ticks_msec() / 1000.0 >= _attack_busy_until:
				_play_animation("hit", 0.08)
		MobState.DEATH:
			_play_animation("death", 0.1)
		_:
			_update_locomotion()


## The looping clip this state + speed wants ("" = leave the current one-shot alone).
func _loco_clip() -> String:
	var moving := _speed > idle_below
	var fast := _speed > run_above
	match server_state:
		MobState.NORMAL:
			return "run" if fast else ("walk" if moving else "idle")
		MobState.ALERT:
			return ("run" if fast else "alert_walk") if moving else "alert_idle"
		MobState.ATTACK, MobState.FLEE, MobState.RETURN:
			return ("run" if fast else "walk") if moving else "combat_idle"
		MobState.DISTRACTED:
			return "walk" if moving else "look_around"
	return ""


func _update_locomotion() -> void:
	if anim_player == null or is_dead or is_cardboard or is_culled:
		return
	var cur := String(anim_player.current_animation)
	if cur != "" and not cur in LOCO_CLIPS and anim_player.is_playing():
		var now := Time.get_ticks_msec() / 1000.0
		if now < _oneshot_free_at or (_oneshot_need_move and _speed <= idle_below):
			return                               # a one-shot is still playing
	var want := _loco_clip()
	if want == "":
		if anim_player.is_playing():
			return
		want = "combat_idle" if server_state == MobState.HIT or server_state == MobState.SURPRISED else "idle"
	if not anim_player.has_animation(want):
		want = {"alert_walk": "walk", "alert_idle": "idle", "combat_idle": "idle", "look_around": "idle", "run": "walk"}.get(want, want)
		if not anim_player.has_animation(want):
			return
	var ref := run_anim_speed if want == "run" else (walk_anim_speed if want.ends_with("walk") else 0.0)
	anim_player.speed_scale = clampf(_speed / ref, 0.3, 3.0) if ref > 0.0 else 1.0
	if want != cur:
		anim_player.play(want, loco_blend)


## Plays a server mob_action. "attack:<anim>" / "enrage:<anim>" carry the animation the designer picked; an
## attack's damage lands `windup` seconds later on the server (the telegraph ring lasts exactly that long).
func handle_server_action(action_type: String, damage: float = 0.0, aoe_radius: float = 0.0, windup: float = 0.0) -> void:
	var kind := action_type.get_slice(":", 0)
	var anim := action_type.get_slice(":", 1) if action_type.contains(":") else kind
	match kind:
		"death":
			is_dead = true
			if health_bar_label:
				health_bar_label.visible = false
			_play_animation("death", 0.1)
		"respawn":
			is_dead = false
			if health_bar_label:
				health_bar_label.visible = true
			_play_animation("idle", 0.0)
		"hit":
			_spawn_floating_damage_number(damage)
		"evade":                                   # walking home: immune (server)
			_spawn_floating_damage_number(0.0, "Evade")
		"flinch":
			if Time.get_ticks_msec() / 1000.0 >= _attack_busy_until:
				_play_animation("hit", 0.08)
		"enrage":
			_spawn_enrage_flash()
			_play_animation(anim, 0.15)
		"attack":
			if aoe_radius > 0.0:
				_spawn_telegraph_ring(aoe_radius, Color(1.0, 0.3, 0.1, 0.65), maxf(windup, 0.2))
			_play_attack(anim, windup)
		_:
			# other cues ("alert", "help", ...): play a clip of that name if the model has one, else nothing
			if anim_player and anim_player.has_animation(anim):
				_play_animation(anim, 0.1)


func _spawn_telegraph_ring(radius: float, color: Color, duration: float = 1.2) -> void:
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
	ring.scale = Vector3(0.2, 1.0, 0.2)
	tween.tween_property(ring, "scale", Vector3.ONE, duration)
	tween.tween_property(mat, "albedo_color:a", 0.0, 0.25)
	tween.tween_callback(ring.queue_free)


func _spawn_enrage_flash() -> void:
	if health_bar_label:
		health_bar_label.modulate = Color(1.0, 0.15, 0.15)
	print("[BOSS] %s transitioned to Phase %d!" % [name, enrage_phase + 1])


func _spawn_floating_damage_number(damage_amt: float, text := "") -> void:
	if is_culled:
		return
		
	var float_label = Label3D.new()
	float_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	float_label.font_size = 42 if is_boss else 36
	float_label.outline_size = 8
	float_label.modulate = Color(0.75, 0.85, 1.0) if text != "" else Color(1.0, 0.9, 0.1)
	float_label.text = text if text != "" else "-%d" % roundi(damage_amt)
	# the game marks its own hits with the element matchup style (weak / neutral / resist, onw_number_style meta)
	if text == "" and has_meta("onw_number_style"):
		var sty: Dictionary = get_meta("onw_number_style")
		if Time.get_ticks_msec() - int(sty.get("at", 0)) < 1500:
			float_label.modulate = sty.get("color", float_label.modulate)
			if String(sty.get("mark", "")) != "":
				float_label.text += " " + String(sty.mark)
	float_label.position = Vector3(randf_range(-0.5, 0.5), 2.8 if is_boss else 2.4, randf_range(-0.5, 0.5))
	add_child(float_label)
	
	var tween = create_tween()
	tween.tween_property(float_label, "position:y", float_label.position.y + 1.4, 0.9)
	tween.parallel().tween_property(float_label, "modulate:a", 0.0, 0.9)
	tween.tween_callback(float_label.queue_free)


func _play_attack(anim: String, windup: float) -> void:
	var clip := anim
	if anim == "attack" and not attack_variants.is_empty():
		var pool := Array(attack_variants).filter(func(c): return c != _last_variant and anim_player and anim_player.has_animation(c))
		if not pool.is_empty():
			clip = pool.pick_random()
	_last_variant = clip
	var strike := float(strike_times.get(clip, 0.0))
	var spd := clampf(strike / windup, 0.6, 2.5) if strike > 0.0 and windup > 0.05 else 1.0
	_play_animation(clip, 0.12, spd)
	var now := Time.get_ticks_msec() / 1000.0
	if strike > 0.0:
		_attack_busy_until = now + strike / spd
		_oneshot_free_at = now + (strike + attack_recover) / spd
		_oneshot_need_move = true


func _play_animation(anim_name: String, blend_time: float = 0.2, custom_speed: float = 1.0) -> void:
	if anim_player and not anim_name in LOCO_CLIPS:
		anim_player.speed_scale = 1.0           # one-shots at their own pace
		_oneshot_need_move = false
		_oneshot_free_at = Time.get_ticks_msec() / 1000.0 + float(oneshot_max.get(anim_name, 1e6)) / custom_speed
	if anim_player:
		if anim_player.has_animation(anim_name):
			anim_player.play(anim_name, blend_time, custom_speed)
		elif anim_player.has_animation("attack_1"):
			anim_player.play("attack_1", blend_time, custom_speed)
