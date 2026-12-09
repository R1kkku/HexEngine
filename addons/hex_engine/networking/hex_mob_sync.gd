class_name HexMobSync
extends Node3D

## Keeps one HexClientMob puppet per server mob of a zone, fed by SpacetimeDB row callbacks.
##
## The server (HexEngine core in your SpacetimeDB module) runs the AI; this node only mirrors the
## `mob_entity` rows and plays the `mob_action` events. It doesn't depend on a particular SDK:
## - With the Flametime "SpacetimeDB Client SDK" call `bind_tables(client.db)` once you're subscribed
##   (`SELECT * FROM mob_entity WHERE zone = '<zone>'`, `SELECT * FROM mob_action WHERE zone = '<zone>'`).
## - With anything else, call `apply_mob_row(row)`, `remove_mob(entity_id)` and `apply_action(row)` yourself.
##   A row may be the SDK's generated object or a Dictionary with the same field names.
##
## Mob attacks / taunts are reducers of YOUR module: connect `mob_clicked` or call them yourself. A client never
## sends a damage number.

signal mob_spawned(entity_id: int, mob: HexClientMob)
signal mob_despawned(entity_id: int)
## action: "alert", "surprised", "attack:<anim>", "hit", "flinch", "death", "respawn", "flee", "return",
## "distracted", "enrage:<anim>". For "attack:" the damage lands `windup` seconds later on the server.
signal mob_action(entity_id: int, action: String, target: PackedByteArray, damage: float, aoe_radius: float, windup: float)

## Only rows of this zone are shown (empty = every row it is given).
@export var zone: String = ""
## Scene per mob_type_id (each must have a HexClientMob root). Falls back to `default_mob_scene`.
@export var mob_scenes: Dictionary = {}
@export var default_mob_scene: PackedScene = null
## Mobs are added under this node (default: this node).
@export var mobs_parent: Node3D = null
## Seconds a dead mob's puppet stays after its row is deleted (row deletes happen on zone reloads only;
## normal deaths keep the row in the Death state until respawn).
@export var despawn_delay: float = 0.0

var mobs: Dictionary = {}        # entity_id -> HexClientMob


func _ready() -> void:
	if mobs_parent == null:
		mobs_parent = self


var _bound_db: Object = null


## Wires the Flametime SDK tables (client.db). A second call with the same db only re-reads the rows; after a
## reconnect (new client) pass the new db.
func bind_tables(db: Object) -> void:
	if db == _bound_db:
		for row in db.get("mob_entity").iter():
			apply_mob_row(row)
		return
	_bound_db = db
	var ent = db.get("mob_entity")
	var act = db.get("mob_action")
	if ent:
		ent.on_insert(apply_mob_row)
		ent.on_update(func(_old, new_row): apply_mob_row(new_row))
		ent.on_delete(func(row): remove_mob(int(_field(row, "entity_id", 0))))
		for row in ent.iter():
			apply_mob_row(row)
	if act:
		act.on_insert(apply_action)


func apply_mob_row(row) -> void:
	var z := str(_field(row, "zone", ""))
	if zone != "" and z != zone:
		return
	var id := int(_field(row, "entity_id", 0))
	var type_id := str(_field(row, "mob_type_id", ""))
	var mob: HexClientMob = mobs.get(id)
	if mob == null or not is_instance_valid(mob):
		mob = _spawn(id, type_id, _vec(_field(row, "position", Vector3.ZERO)), float(_field(row, "rotation_y", 0.0)))
		if mob == null:
			return
	mob.max_hp = float(_field(row, "max_hp", 1.0))
	mob.enrage_phase = int(_field(row, "enrage_phase", 0))
	mob.target_identity = _opt_bytes(_field(row, "target", null))
	mob.update_from_server(_vec(_field(row, "position", Vector3.ZERO)), float(_field(row, "rotation_y", 0.0)),
			_enum(_field(row, "state", 0)), float(_field(row, "hp", 0.0)))


func remove_mob(entity_id: int) -> void:
	var mob: HexClientMob = mobs.get(entity_id)
	mobs.erase(entity_id)
	if mob and is_instance_valid(mob):
		if despawn_delay > 0.0:
			get_tree().create_timer(despawn_delay).timeout.connect(mob.queue_free)
		else:
			mob.queue_free()
	mob_despawned.emit(entity_id)


func apply_action(row) -> void:
	var z := str(_field(row, "zone", ""))
	if zone != "" and z != zone:
		return
	var id := int(_field(row, "mob_entity_id", 0))
	var what := str(_field(row, "action", ""))
	var target := _opt_bytes(_field(row, "target", null))
	var dmg := float(_field(row, "damage", 0.0))
	var aoe := float(_field(row, "aoe_radius", 0.0))
	var windup := float(_field(row, "windup", 0.0))
	var mob: HexClientMob = mobs.get(id)
	if mob and is_instance_valid(mob):
		mob.handle_server_action(what, dmg, aoe, windup)
	mob_action.emit(id, what, target, dmg, aoe, windup)


## Removes every puppet (zone change / disconnect).
func clear() -> void:
	for id in mobs.keys():
		remove_mob(id)


func _spawn(id: int, type_id: String, pos: Vector3, rot_y: float) -> HexClientMob:
	var scene: PackedScene = mob_scenes.get(type_id, default_mob_scene)
	var mob: HexClientMob
	if scene:
		var inst := scene.instantiate()
		mob = inst as HexClientMob
		if mob == null:
			# any other scene (e.g. an offline HexAI mob) is used as the puppet's model only: its own AI is
			# switched off, the server drives it
			mob = HexClientMob.new()
			inst.set_script(null)            # no local AI: the server drives the mob
			inst.process_mode = Node.PROCESS_MODE_DISABLED
			if inst is Node3D:
				(inst as Node3D).transform = Transform3D.IDENTITY
			if inst is CollisionObject3D:
				(inst as CollisionObject3D).collision_layer = 0
			mob.add_child(inst)
			mob.model_3d_root = inst as Node3D
			var ap := inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
			if ap:
				mob.anim_player = ap
	else:
		mob = HexClientMob.new()
		var mi := MeshInstance3D.new()
		mi.name = "MeshInstance3D"
		var cap := CapsuleMesh.new()
		mi.mesh = cap
		mi.position.y = 1.0
		mob.add_child(mi)
	mob.mob_entity_id = id
	mob.mob_type_id = type_id
	mob.name = "Mob_%d" % id
	mobs_parent.add_child(mob)
	mob.snap_to(pos, rot_y)
	mobs[id] = mob
	mob_spawned.emit(id, mob)
	return mob


# ---------------------------------------------------------------- row helpers (SDK object or Dictionary)

static func _field(row, name: String, default_value = null):
	if row is Dictionary:
		return row.get(name, default_value)
	if row is Object:
		var v = row.get(name)
		return default_value if v == null else v
	return default_value


static func _vec(v) -> Vector3:
	if v is Vector3:
		return v
	if v is Dictionary:
		return Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))
	return Vector3.ZERO


## Rust enum (SDK RustEnum .value, Dictionary {"value": n}, name String or plain int) -> HexClientMob.MobState
static func _enum(v) -> int:
	if v is int:
		return v
	if v is String or v is StringName:
		return max(0, HexClientMob.STATE_NAMES.find(str(v).to_lower()))
	if v is Dictionary:
		return int(v.get("value", 0))
	if v is Object:
		return int(v.get("value"))
	return 0


## Option<Identity> -> bytes (empty = none)
static func _opt_bytes(v) -> PackedByteArray:
	if v is PackedByteArray:
		return v
	if v is Object and v.has_method("is_some"):
		return v.unwrap() if v.is_some() else PackedByteArray()
	return PackedByteArray()
