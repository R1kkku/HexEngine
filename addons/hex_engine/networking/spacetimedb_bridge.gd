class_name SpacetimeDBBridge
extends Node

## Connects the HexEngine demo to a real SpacetimeDB 2.x server running the HexEngine demo module
## (`spacetimedb_server/`), through the "SpacetimeDB Client SDK" Godot addon (BSATN over WebSockets).
##
## Setup (the SDK is not shipped with HexEngine):
##   1. Install the SpacetimeDB Client SDK addon into `res://addons/SpacetimeDB` and enable it.
##   2. Publish the module (`spacetime publish hex-demo` in spacetimedb_server/), import the spawns
##      (Project > Tools > Export Spawners, then `spacetime call hex-demo hex_import_spawns ...`).
##   3. In the SDK's panel add the module (name `hex-demo`, alias `hex_demo`) and generate the bindings.
##   4. Run the demo. Without the SDK / bindings the bridge stays offline and the demo plays single-player.
##
## Everything here is server-authoritative: attacks send the skill id, never a damage number.

signal connected_to_server()
signal disconnected_from_server()
signal mob_spawned(mob_id: int, client_node: HexClientMob)
signal mob_despawned(mob_id: int)
signal loot_received(item_name: String, gold: int, xp: int)
signal boss_action_triggered(mob_id: int, action_type: String, aoe_radius: float)

@export var server_url: String = "http://127.0.0.1:3000"
@export var database: String = "hex-demo"
@export var zone: String = "MMOWorldLevel"
@export var player_name: String = "Adventurer"
## The generated module client of the SDK (module_<alias>_client.gd).
@export_file("*.gd") var module_client_script: String = "res://spacetime_bindings/schema/module_hex_demo_client.gd"
@export var auto_connect: bool = true
@export var client_mob_scene: PackedScene = null
## The local player. It is moved to where the server has it (re-joining keeps your old spot) and after a
## refused move. Default: a sibling node named "Player".
@export var player: Node3D = null
## Movement reports per second.
@export var send_rate: float = 10.0

var client: Node = null
var sync: HexMobSync = null
var is_connected: bool = false
var my_identity: PackedByteArray = PackedByteArray()
var active_mobs: Dictionary:
	get:
		return sync.mobs if sync else {}

var _joined := false
## Where a dead character comes back (default: the player's position when the scene starts).
var respawn_point := Vector3.ZERO
var _send_t := 0.0


func _ready() -> void:
	if player == null and get_parent():
		player = get_parent().get_node_or_null("Player") as Node3D
	if player:
		respawn_point = player.global_position
	if auto_connect:
		connect_to_spacetimedb.call_deferred()


func connect_to_spacetimedb(url: String = "") -> void:
	if not url.is_empty():
		server_url = url
	if not ResourceLoader.exists(module_client_script):
		push_warning("[SpacetimeDB Bridge] No SDK bindings at %s: playing offline." % module_client_script)
		return
	var opts_class: Script = _global_class("SpacetimeDBConnectionOptions")
	if opts_class == null:
		push_warning("[SpacetimeDB Bridge] SpacetimeDB Client SDK addon not installed: playing offline.")
		return
	client = (load(module_client_script) as Script).new()
	client.set("token_save_path", "user://hex_demo_token.dat")
	add_child(client)
	client.connected.connect(_on_connected)
	client.disconnected.connect(_on_disconnected)
	client.connection_error.connect(func(code, reason): push_warning("[SpacetimeDB Bridge] %s (%s)" % [reason, code]))
	var o = opts_class.new()
	o.one_time_token = false
	print("[SpacetimeDB Bridge] Connecting to %s (%s)" % [server_url, database])
	client.connect_db(server_url, database, o)


func _on_connected(identity: PackedByteArray, _token: String) -> void:
	my_identity = identity
	var z := zone.replace("'", "''")
	var sub = client.subscribe(PackedStringArray([
		"SELECT * FROM mob_entity WHERE zone = '%s'" % z,
		"SELECT * FROM mob_action WHERE zone = '%s'" % z,
		"SELECT * FROM demo_player WHERE identity = :sender",
		"SELECT * FROM loot_event WHERE player = :sender",
	]))
	sub.applied.connect(_on_applied, CONNECT_ONE_SHOT)


func _on_applied(_a = null) -> void:
	is_connected = true
	# online the server owns every mob: the scene's offline AI mobs go away
	for n in get_tree().get_nodes_in_group("HexEnemy"):
		if not n is HexClientMob:
			n.queue_free()
	if sync == null:
		sync = HexMobSync.new()
		sync.name = "HexMobSync"
		sync.zone = zone
		sync.default_mob_scene = client_mob_scene
		sync.mob_spawned.connect(func(id, m): mob_spawned.emit(id, m))
		sync.mob_despawned.connect(func(id): mob_despawned.emit(id))
		sync.mob_action.connect(func(id, what, _t, _d, aoe, _w):
			if what.begins_with("attack:") or what.begins_with("enrage:"):
				boss_action_triggered.emit(id, what.get_slice(":", 1), aoe))
		get_parent().add_child(sync)
	sync.bind_tables(client.db)
	client.db.loot_event.on_insert(func(row):
		if row.player == my_identity:
			loot_received.emit(row.item_name, row.gold, row.xp))
	connected_to_server.emit()
	print("[SpacetimeDB Bridge] Connected, %d mobs in zone '%s'." % [sync.mobs.size(), zone])


func _on_disconnected() -> void:
	is_connected = false
	_joined = false
	if sync:
		sync.clear()
	disconnected_from_server.emit()


## Movement (throttled to send_rate). The first call joins the zone at that position.
func send_player_transform(pos: Vector3, rot_y: float) -> void:
	if not is_connected:
		return
	if not _joined:
		_joined = true
		var c = client.reducers.demo_join(player_name, zone, pos)
		c.on_ok.connect(func(_r = null): _sync_from_server(respawn_point), CONNECT_ONE_SHOT)
		c.on_ok_empty.connect(func(_r = null): _sync_from_server(respawn_point), CONNECT_ONE_SHOT)
		return
	if _resyncing:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - _send_t < 1.0 / maxf(send_rate, 1.0):
		return
	_send_t = now
	var m = client.reducers.demo_move(pos, wrapf(rot_y, -PI, PI))
	m.on_error.connect(func(err: String):
		if err.contains("too fast") or err.contains("dead"):
			_sync_from_server(respawn_point), CONNECT_ONE_SHOT)


## This player's row on the server (null before joining).
func my_row():
	return client.db.demo_player.identity.find(my_identity) if is_connected else null


var _resyncing := false


## Puts the local player where the server has it; a dead character respawns at `fallback`.
func _sync_from_server(fallback: Vector3) -> void:
	var row = my_row()
	if row == null:
		return
	if row.hp <= 0.0:
		_resyncing = true
		var c = client.reducers.demo_respawn(fallback)
		var done := func(_r = null):
			_resyncing = false
			_snap_player(fallback)
		c.on_ok.connect(done, CONNECT_ONE_SHOT)
		c.on_ok_empty.connect(done, CONNECT_ONE_SHOT)
		c.on_error.connect(func(_e): _resyncing = false, CONNECT_ONE_SHOT)
		return
	_snap_player(row.position)


func _snap_player(p: Vector3) -> void:
	if player and is_instance_valid(player):
		player.global_position = p
		if player is CharacterBody3D:
			(player as CharacterBody3D).velocity = Vector3.ZERO


## The server picks the damage and threat of `skill_id` and checks range + cooldown; the other arguments are only
## kept for the old call signature.
func call_attack_mob(mob_id: int, _damage: int = 0, _threat: int = 0, skill_id: String = "basic_attack") -> void:
	if is_connected:
		client.reducers.demo_attack_mob(mob_id, skill_id)


func call_taunt_mob(mob_id: int) -> void:
	if is_connected:
		client.reducers.demo_taunt(mob_id)


func call_distract(point: Vector3, radius: float = 12.0) -> void:
	if is_connected:
		client.reducers.demo_distract(point, radius)


static func _global_class(class_id: String) -> Script:
	for c in ProjectSettings.get_global_class_list():
		if c["class"] == class_id:
			return load(c["path"])
	return null
