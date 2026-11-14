# HexEngine (Godot 4 & SpacetimeDB MMORPG)

A high-performance, modular AI engine for **Godot 4**, architected specifically for **Authoritative MMORPGs powered by SpacetimeDB**.

---

## Table of Contents
1. [Core Features](#core-features)
2. [MMORPG Architecture: Server vs Client](#mmorpg-architecture-server-vs-client)
3. [How to Edit Mob Spawns & Waypoints in Godot](#how-to-edit-mob-spawns--waypoints-in-godot)
4. [How to Export Spawns to the Server](#how-to-export-spawns-to-the-server)
5. [How the Server Handles Mobs (Optimizations & Culling)](#how-the-server-handles-mobs)
6. [Client-Side Distance Culling & Cardboard Impostor LOD](#client-side-distance-culling--cardboard-impostor-lod)
7. [Repository File Map](#repository-file-map)
8. [Quickstart Guide](#quickstart-guide)

---

## Core Features

- **Full Finite State Machine**:
  - `NORMAL`: Idle & waypoint patrol routines with server hibernation.
  - `ALERT`: Heightened sensory sight and investigative search before returning to normal.
  - `ATTACK`: Chasing, strafing around target, back-stepping if target gets too close, coordinated attacks.
  - `SURPRISED`: Realistic initial shock / spotting reaction upon acquiring hostile target.
  - `DISTRACTED`: Investigating noises, thrown rocks, or spatial sound triggers.
  - `HIT`: Flinch reaction with hit counter and cooldown to prevent player stunlock exploits.
  - `DEATH`: Ragdoll / death animation, alerts nearby allies within radius, loot & respawn management.
  - `FLEE`: Tactical retreat or panic roaming when health drops critically low.
  - `COMPANION`: Follows master / ally, matches walking vs running speed, and assists in combat.
- **Sensory Vision**: Multi-state horizontal FOV cones, vertical sight bounds (min/max levels), obstacle raycasting, and detection awareness meter.
- **Enemy Attack Coordination**: `HexEnemyManager` coordinates incoming attacks so hordes of mobs take turns and attack from front/back/flanks rather than dogpiling simultaneously.
- **Threat & Hate Table**: SpacetimeDB server tracks threat points per player. Mobs dynamically switch aggro to tanks or high-DPS players.
- **Loot & XP System**: Server awards XP and drops items/gold upon mob defeat.
- **In-Editor 3D Spawner & Waypoints Tool**: Place spawners and patrol paths directly in the Godot 3D Viewport with live gizmos.
- **1-Click SpacetimeDB Exporters**:
  - `Export Spawners to SpacetimeDB`: exports spawn points, mob types, and 3D waypoints.
  - `Export Level Obstacles to SpacetimeDB`: exports static collision boxes so server mobs don't clip through walls.

---

## MMORPG Architecture: Server vs Client

In an MMORPG, **clients must never calculate mob AI or decide hit points**.

```
+-----------------------------------------------------------------------------------+
|                                GODOT 4 EDITOR                                     |
|  Designer places HexMobSpawner3D nodes, configures mob types, radius, waypoints   |
+------------------------------------------+----------------------------------------+
                                           |  1-Click Export (JSON)
                                           v
+-----------------------------------------------------------------------------------+
|                             SPACETIMEDB SERVER                                    |
|  1. Tables: mob_definition, mob_spawn, mob_entity, mob_threat, mob_loot_drop      |
|  2. 100ms Scheduled Tick (tick_mobs reducer):                                     |
|     - Server Culling: sleeps if no players within 65m activation radius           |
|     - Calculates distance to players, FOV cones, threat tables                    |
|     - Executes HexEngine State Machine (Normal -> Alert -> Attack -> Hit -> Death)|
|     - Avoids static obstacle boxes exported from Godot                            |
|     - Evaluates attack range & cooldowns; applies damage to player                |
|     - Awards XP, drops loot, and automatically respawns dead mobs                 |
|  3. Pushes row updates & action events to subscribed clients via WebSockets       |
+---------------------+---------------------------------------+---------------------+
                      |                                       |
           WebSockets | Binary Stream              WebSockets | Binary Stream
                      v                                       v
+---------------------------------------+   +---------------------------------------+
|            GODOT CLIENT 1             |   |            GODOT CLIENT 2             |
|  - SpacetimeDBBridge receives updates |   |  - SpacetimeDBBridge receives updates |
|  - Spawns HexClientMob puppets        |   |  - Spawns HexClientMob puppets        |
|  - Cardboard Impostor LOD (30m-65m)   |   |  - Cardboard Impostor LOD (30m-65m)   |
|  - Smooth dead-reckoning interpolation|   |  - Smooth dead-reckoning interpolation|
|  - Plays animations (Walk, Run, Swing)|   |  - Plays animations (Walk, Run, Swing)|
|  - Displays floating damage & HUD     |   |  - Displays floating damage & HUD     |
+---------------------------------------+   +---------------------------------------+
```

---

## How to Edit Mob Spawns & Waypoints in Godot

1. Open your 3D level in Godot (e.g. `demo/scenes/mmo_world_level.tscn`).
2. Add a `HexMobSpawner3D` node to the scene tree.
3. In the Inspector, configure:
   - **Mob Type ID**: Matches the template in SpacetimeDB (e.g. `goblin_warrior`, `forest_wolf`, `orc_berserker`).
   - **Spawn Count**: How many mobs this spawner creates (e.g. 3).
   - **Spawn Radius**: The circle in which mobs spawn and randomly roam.
   - **Respawn Seconds**: Delay before killed mobs respawn (e.g. 20.0s).
   - **Custom Waypoints**:
     - Either enter coordinates directly in the `custom_waypoints` array,
     - OR simply add child `Marker3D` nodes under the spawner! The spawner automatically collects all child markers as its patrol path!

---

## How to Export Spawns to the Server

1. In Godot, click **Project > Tools > Export Spawners to SpacetimeDB**.
2. It generates `res://mob_spawns_export.json`.
3. Click **Project > Tools > Export Level Obstacles to SpacetimeDB** to export walls/rocks into `res://level_obstacles_export.json`.
4. In your terminal, call the SpacetimeDB reducers:
   ```bash
   spacetime call hex_mmo init_spawns --file mob_spawns_export.json
   spacetime call hex_mmo init_obstacles --file level_obstacles_export.json
   ```

---

## Client-Side Distance Culling & Cardboard Impostor LOD

`HexClientMob.gd` features built-in distance optimizations:
- **Near (< 30m)**: Full 3D model, skeletal animations, overhead health bar.
- **Far (30m - 65m) — Cardboard Impostor Mode**: 3D mesh is hidden and switched to a 2D billboard sprite (`Sprite3D`) that faces the camera, drastically cutting draw calls.
- **Culled (> 65m)**: Node sets `visible = false` and pauses processing.

---

## Repository File Map

```
HexEngine_Godot_SpacetimeDB/
├── project.godot                          # Godot 4 project file
├── mob_spawns_export.json                 # Sample exported spawns for SpacetimeDB
├── README.md                              # Architecture & guide
├── addons/hex_engine/
│   ├── plugin.cfg                         # Godot editor plugin manifest
│   ├── hex_engine_plugin.gd               # Editor plugin & tool menu registration
│   ├── core/
│   │   ├── hex_ai.gd                      # Central 3D HexEngine Agent Controller
│   │   ├── hex_behaviour.gd               # Abstract Base Behaviour class
│   │   ├── vision.gd                      # Sensory Vision (FOV cones, sight levels, LOS)
│   │   ├── waypoints.gd                   # Waypoint Manager (Loop, Ping-Pong, Roam)
│   │   ├── animation_bridge.gd            # AnimationPlayer / Tree adapter
│   │   └── enemy_manager.gd               # Attack slot & token coordinator (anti-dogpiling)
│   ├── behaviours/
│   │   ├── normal_state_behaviour.gd      # Idle & waypoint patrol
│   │   ├── alert_state_behaviour.gd       # Heightened awareness & search
│   │   ├── attack_state_behaviour.gd      # Combat, chasing, strafing, attack tokens
│   │   ├── hit_state_behaviour.gd         # Damage flinch & reaction cooldown
│   │   ├── surprised_state_behaviour.gd   # Spotting hostile shock reaction
│   │   ├── distracted_state_behaviour.gd  # Investigating sound/distraction
│   │   ├── flee_behaviour.gd              # Tactical retreat when low HP
│   │   └── companion_behaviour.gd         # Following master/ally & assisting
│   ├── additives/
│   │   ├── hex_distraction.gd             # 3D spatial sound/noise trigger
│   │   └── hex_health.gd                  # HP, damage reception, death signals
│   ├── spawner/
│   │   ├── hex_mob_spawner_3d.gd          # Visual in-editor 3D spawner & waypoint node
│   │   ├── hex_spawner_exporter.gd        # 1-Click JSON spawns exporter for SpacetimeDB
│   │   └── hex_navmesh_exporter.gd        # 1-Click static obstacles exporter for SpacetimeDB
│   └── networking/
│       ├── hex_client_mob.gd              # Cardboard LOD client puppet for MMO
│       └── spacetimedb_bridge.gd          # WebSocket bridge for SpacetimeDB
├── spacetimedb_server/
│   ├── Cargo.toml                         # Rust module manifest
│   ├── README.md                          # Server setup & publishing guide
│   └── src/
│       ├── lib.rs                         # Database tables, threat, loot, culling & 100ms AI tick
│       ├── spatial.rs                     # 3D Vector math, FOV, distance & yaw
│       ├── mob_definition.rs              # Monster template definitions (Goblin, Wolf, Orc)
│       └── mob_ai.rs                      # Server-side HexEngine state machine types
└── demo/
    ├── scenes/
    │   ├── mob_enemy.tscn                 # Pre-configured 3D Mob Scene
    │   └── mmo_world_level.tscn           # Playable Demo Level with spawners
    └── scripts/
        ├── mmo_hud.gd                     # MMORPG HUD (Target frame, HP, Gold, XP)
        └── player_controller.gd           # 3D Player controller (attack & distract)
```

---

## Quickstart Guide

### 1. Running Locally in Godot
1. Open Godot 4.3+, click **Import**, and select `project.godot`.
2. Open `demo/scenes/mmo_world_level.tscn` and press **F5**.
3. Use **WASD** to move, **Left Click** to target and attack, and **Right Click** to throw a distraction rock.

### 2. Running with SpacetimeDB Authoritative Server
1. Start SpacetimeDB:
   ```bash
   spacetime start
   ```
2. Publish the module:
   ```bash
   cd spacetimedb_server
   spacetime publish hex_mmo
   ```
3. Load spawns and obstacles:
   ```bash
   spacetime call hex_mmo init_spawns --file ../mob_spawns_export.json
   spacetime call hex_mmo init_obstacles --file ../level_obstacles_export.json
   ```
4. Run `mmo_world_level.tscn` in Godot. The client connects to `ws://127.0.0.1:3000`, spawns the mobs, and streams movement and combat in real time!
