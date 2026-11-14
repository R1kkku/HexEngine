class_name SpacetimeDBBridge
extends Node

## SpacetimeDB Connection & Subscription Bridge for Godot 4.
## Manages WebSocket connection to the SpacetimeDB backend,
## receives MobEntity updates, Boss Actions, and Loot drops.
## Spawns and updates visual HexClientMob puppets in the 3D world.

signal connected_to_server()
signal disconnected_from_server()
signal mob_spawned(mob_id: int, client_node: HexClientMob)
signal mob_despawned(mob_id: int)
signal loot_received(item_name: String, gold: int, xp: int)
signal boss_action_triggered(mob_id: int, action_type: String, aoe_radius: float)

@export var server_url: String = "ws://127.0.0.1:3000/v1/database/hex_mmo/subscribe"
@export var auto_connect: bool = true
@export var client_mob_scene: PackedScene = null

var ws_peer: WebSocketPeer = WebSocketPeer.new()
var is_connected: bool = false
var active_mobs: Dictionary = {} # mob_entity_id -> HexClientMob

func _ready() -> void:
	if auto_connect:
		connect_to_spacetimedb()


func connect_to_spacetimedb(url: String = "") -> void:
	if not url.is_empty():
		server_url = url
	
	print("[SpacetimeDB Bridge] Connecting to: ", server_url)
	var err = ws_peer.connect_to_url(server_url)
	if err != OK:
		push_warning("[SpacetimeDB Bridge] Connection initiate failed with error code: %d" % err)


func _process(_delta: float) -> void:
	ws_peer.poll()
	var state = ws_peer.get_ready_state()
	
	if state == WebSocketPeer.STATE_OPEN:
		if not is_connected:
			is_connected = true
			connected_to_server.emit()
			print("[SpacetimeDB Bridge] Connected successfully!")
			_subscribe_to_tables()
		
		while ws_peer.get_available_packet_count() > 0:
			var packet = ws_peer.get_packet()
			_handle_packet(packet.get_string_from_utf8())
			
	elif state == WebSocketPeer.STATE_CLOSED:
		if is_connected:
			is_connected = false
			disconnected_from_server.emit()
			print("[SpacetimeDB Bridge] Disconnected from server.")


func _subscribe_to_tables() -> void:
	var sub_msg = {
		"Subscribe": {
			"query_strings": [
				"SELECT * FROM mob_entity",
				"SELECT * FROM mob_action",
				"SELECT * FROM mob_loot_drop",
				"SELECT * FROM player"
			]
		}
	}
	send_json(sub_msg)


func _handle_packet(raw_text: String) -> void:
	var parsed = JSON.parse_string(raw_text)
	if not (parsed is Dictionary):
		return
	
	var data = parsed as Dictionary
	
	if data.has("TableUpdate"):
		var table_name = data["TableUpdate"].get("table_name", "")
		var updates = data["TableUpdate"].get("updates", [])
		
		if table_name == "mob_entity":
			for row_update in updates:
				_process_mob_row_update(row_update)
		elif table_name == "mob_action":
			for action_row in updates:
				_process_mob_action(action_row)
		elif table_name == "mob_loot_drop":
			for loot_row in updates:
				_process_loot_drop(loot_row)


func _process_mob_row_update(update_data: Dictionary) -> void:
	var row = update_data.get("row", {})
	if row.is_empty():
		return
	
	var entity_id = int(row.get("entity_id", 0))
	var pos_data = row.get("position", {"x": 0, "y": 0, "z": 0})
	var new_pos = Vector3(float(pos_data.x), float(pos_data.y), float(pos_data.z))
	var rot_y = float(row.get("rotation_y", 0.0))
	var state = int(row.get("state", 0))
	var hp = int(row.get("current_hp", 100))
	var mob_type = str(row.get("mob_type_id", "goblin_warrior"))
	
	if active_mobs.has(entity_id):
		var mob = active_mobs[entity_id] as HexClientMob
		if is_instance_valid(mob):
			mob.update_from_server(new_pos, rot_y, state, hp)
	else:
		_spawn_client_mob(entity_id, mob_type, new_pos, rot_y, state, hp)


func _spawn_client_mob(entity_id: int, mob_type: String, pos: Vector3, rot_y: float, state: int, hp: int) -> void:
	var mob_node: HexClientMob = null
	
	if client_mob_scene:
		mob_node = client_mob_scene.instantiate() as HexClientMob
	else:
		mob_node = HexClientMob.new()
	
	mob_node.name = "Mob_%d_%s" % [entity_id, mob_type]
	mob_node.mob_entity_id = entity_id
	mob_node.mob_type_id = mob_type
	mob_node.global_position = pos
	mob_node.rotation.y = rot_y
	
	add_child(mob_node)
	active_mobs[entity_id] = mob_node
	mob_node.update_from_server(pos, rot_y, state, hp)
	mob_spawned.emit(entity_id, mob_node)


func _process_mob_action(action_data: Dictionary) -> void:
	var row = action_data.get("row", {})
	var mob_id = int(row.get("mob_entity_id", 0))
	var action_type = str(row.get("action_type", ""))
	var target_id = int(row.get("target_id", 0))
	var damage = int(row.get("damage", 0))
	var aoe_radius = float(row.get("aoe_radius", 0.0))
	
	if active_mobs.has(mob_id):
		var mob = active_mobs[mob_id] as HexClientMob
		if is_instance_valid(mob):
			mob.handle_server_action(action_type, target_id, damage, aoe_radius)
			
	if aoe_radius > 0.0:
		boss_action_triggered.emit(mob_id, action_type, aoe_radius)


func _process_loot_drop(loot_data: Dictionary) -> void:
	var row = loot_data.get("row", {})
	var item_name = str(row.get("item_name", "Item"))
	var gold = int(row.get("gold_amount", 0))
	var xp = int(row.get("xp_awarded", 0))
	
	loot_received.emit(item_name, gold, xp)


## Attack Reducer Call with configurable threat & skill ID
func call_attack_mob(mob_id: int, damage: int, threat: int = 0, skill_id: String = "basic_attack") -> void:
	var threat_val = threat if threat > 0 else damage
	var reducer_call = {
		"CallReducer": {
			"reducer": "player_attack_mob",
			"args": [mob_id, damage, threat_val, skill_id]
		}
	}
	send_json(reducer_call)


## Tank Taunt Reducer Call (Instant 1.5x top threat)
func call_taunt_mob(mob_id: int) -> void:
	var reducer_call = {
		"CallReducer": {
			"reducer": "player_taunt_mob",
			"args": [mob_id]
		}
	}
	send_json(reducer_call)


## Distraction Call
func call_distract(point: Vector3, radius: float = 12.0) -> void:
	var reducer_call = {
		"CallReducer": {
			"reducer": "player_distract",
			"args": [point.x, point.y, point.z, radius]
		}
	}
	send_json(reducer_call)


## Reports player transform
func send_player_transform(pos: Vector3, rot_y: float) -> void:
	var reducer_call = {
		"CallReducer": {
			"reducer": "update_player_transform",
			"args": [{"x": pos.x, "y": pos.y, "z": pos.z}, rot_y]
		}
	}
	send_json(reducer_call)


func send_json(dict: Dictionary) -> void:
	if ws_peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws_peer.send_text(JSON.stringify(dict))
