# HexEngine - SpacetimeDB MMORPG Server Module

This Rust module provides the **authoritative server backend** for mobs in an MMORPG using **SpacetimeDB**.

## Architecture Overview

```
                                  +-----------------------------+
                                  |     Godot 4 Editor          |
                                  | (Level Design & Spawners)   |
                                  +--------------+--------------+
                                                 |
                                                 | "Export Spawners" (JSON)
                                                 v
+------------------------+       +---------------+---------------+       +------------------------+
|    Godot MMO Client    |<=====>|      SpacetimeDB Server       |<=====>|    Godot MMO Client    |
| (Interpolation, Visual |       | (Authoritative HexEngine State |       | (Interpolation, Visual |
|  Puppet, Animations)   |       |  Machine, Aggro, Health, Tick)|       |  Puppet, Animations)   |
+------------------------+       +-------------------------------+       +------------------------+
```

1. **Authoritative Simulation**:
   - The server maintains the true positions, health points, aggro targets, and states of all mobs.
   - Clients **never** tell the server where a mob is or how much damage it decided to take. Clients only send player inputs (e.g. `player_attack_mob(mob_id, 25)`).

2. **Scheduled 100ms AI Heartbeat (`tick_mobs`)**:
   - SpacetimeDB schedules a recurring tick at 10 Hz (100ms interval).
   - In each tick:
     - **Sensory Check**: Finds nearest players within `aggro_radius` and field-of-view cone.
     - **Normal / Alert State**: Moves along waypoints defined in Godot or wanders in spawn radius.
     - **Attack State**: Chases target player, rotates to face them, and if within `attack_range`, checks attack cooldown and executes attack.
     - **Combat Actions**: Emits rows in `MobAction` table ("attack", "hit", "death") which are pushed to all connected Godot clients to trigger visual animations and audio.
     - **Respawn**: Dead mobs automatically respawn at their spawn point when `respawn_seconds` elapses.

---

## Prerequisites & Installation

1. Install **SpacetimeDB CLI**:
   ```bash
   # Windows (PowerShell)
   iwr https://install.spacetimedb.com -useb | iex
   ```
2. Ensure you have Rust and the `wasm32-unknown-unknown` target installed:
   ```bash
   rustup target add wasm32-unknown-unknown
   ```

---

## Building and Publishing the Module

1. Start your local SpacetimeDB server:
   ```bash
   spacetime start
   ```

2. Publish the module to your local database (named `hex_mmo`):
   ```bash
   cd spacetimedb_server
   spacetime publish hex_mmo
   ```

---

## Loading Spawns Exported from Godot

When you place and configure `HexMobSpawner3D` nodes in Godot, use the menu:
**Project > Tools > Export Spawners to SpacetimeDB** (or run `HexSpawnerExporter.export_spawners_from_scene()`).

This produces `mob_spawns_export.json`.

To load it into SpacetimeDB:
```bash
spacetime call hex_mmo init_spawns --file ../mob_spawns_export.json
```

Or call the reducer directly from a web dashboard or game server script!

---

## Tables Reference

| Table | Description |
|---|---|
| `mob_definition` | Monster templates (Goblin, Wolf, Orc) with HP, speeds, damage, ranges. |
| `mob_spawn` | Spawn locations, count, wander radius, and waypoint lists imported from Godot. |
| `mob_entity` | Live active monster instances in the MMORPG world (X, Y, Z, rotation, HP, state, target player). |
| `mob_action` | Real-time action broadcast events (attack, hit, death, alert) streamed to clients. |
| `player` | Player position, rotation, and current HP. |

