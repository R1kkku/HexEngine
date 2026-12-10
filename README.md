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
|  1. Tables: mob_definition, mob_spawn, mob_entity (public, slim), mob_action      |
|     (event), mob_brain + mob_threat (private)                                     |
|  2. 100ms scheduled tick (hex_tick, internal only):                               |
|     - Sleeps mobs with no player within 75 m (bosses never sleep)                 |
|     - View cones, hearing, threat, attack slots, call for help, leash, flee       |
|     - Telegraphed attacks (wind-up), boss movesets, enrage phases, respawn        |
|     - Mob hits go through the host's damage_target (its blocks / armour / death)  |
|     - Host statuses (stun/root/slow/silence); Returning mobs evade all damage     |
|  3. Player hits: the HOST decides the damage, then calls hex::damage_mob()        |
|  4. Pushes row updates & action events to subscribed clients via WebSockets       |
+---------------------+---------------------------------------+---------------------+
                      |                                       |
           WebSockets | Binary Stream              WebSockets | Binary Stream
                      v                                       v
+---------------------------------------+   +---------------------------------------+
|            GODOT CLIENT 1             |   |            GODOT CLIENT 2             |
|  - HexMobSync mirrors mob_entity rows |   |  - HexMobSync mirrors mob_entity rows |
|  - One HexClientMob puppet per mob    |   |  - One HexClientMob puppet per mob    |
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
4. In your terminal, import them as the database owner (an empty zone = the export's own zone):
   ```bash
   spacetime call -s local hex-demo hex_import_spawns '""' "$(jq -Rs . mob_spawns_export.json)"
   spacetime call -s local hex-demo hex_import_obstacles '""' "$(jq -Rs . level_obstacles_export.json)"
   ```
   Importing a zone again replaces its spawns, mobs and obstacles. A spawner's custom HP / damage / cooldown
   apply to its own mobs only; its moveset and enrage phases are stored per mob type.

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
│       ├── hex_mob_sync.gd                # One puppet per server mob row (SDK-agnostic)
│       └── spacetimedb_bridge.gd          # Demo glue for the SpacetimeDB Client SDK addon
├── spacetimedb_server/
│   ├── Cargo.toml                         # Rust module manifest
│   ├── README.md                          # Server setup & publishing guide
│   └── src/
│       ├── hex/                           # THE ENGINE: copy into your own module
│       │   ├── mod.rs                     # tables, 10 Hz AI tick, threat, imports, damage_mob()
│       │   ├── spatial.rs                 # math on the host's Vector3
│       │   └── host_api.md                # hooks a host module provides
│       ├── host.rs                        # the demo's hooks
│       └── lib.rs                         # the demo module (players, movement, attacks)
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
1. Start SpacetimeDB 2.x (`spacetime start`) and publish the module:
   ```bash
   cd spacetimedb_server
   cargo build --release --target wasm32-unknown-unknown
   spacetime publish -s local hex-demo
   ```
2. Import the demo's spawns (exported from `mmo_world_level.tscn`, zone `MMOWorldLevel`):
   ```bash
   spacetime call -s local hex-demo hex_import_spawns '""' "$(jq -Rs . ../mob_spawns_export.json)"
   ```
3. Install the **SpacetimeDB Client SDK** Godot addon (`res://addons/SpacetimeDB`, not shipped here), add the
   module in its panel (name `hex-demo`, alias `hex_demo`) and generate the bindings.
4. Run `mmo_world_level.tscn`. `SpacetimeDBBridge` connects (`server_url`, default `http://127.0.0.1:3000`),
   removes the scene's offline AI mobs and shows the server's mobs as puppets. Without the SDK or bindings the
   demo plays offline with the local HexAI mobs.

Tested on SpacetimeDB 2.18 (2026-12-09): server tests for import / admin guard / speed check / range /
cooldowns / aggro / chase / leash / roam / boss moveset + enrage / taunt / distract, and a WebSocket client run
of the demo scene (6 puppets, offline AI removed, a server-decided hit, re-join resumes at the saved spot,
death then respawn). A separate WebSocket client test covered the mob death and respawn events.
