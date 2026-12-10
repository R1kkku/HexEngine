# HexEngine server (SpacetimeDB 2.x)

Server-authoritative mob AI that runs inside a SpacetimeDB module.

```
src/hex/          the engine: copy this folder into your own module
  mod.rs          tables, the 10 Hz AI tick, threat, import reducers, taunt / distract, damage_mob()
  spatial.rs      math on the host's Vector3 (HexVec trait)
  host_api.md     the 5 hooks your module provides + every table and reducer
src/host.rs       the demo's hooks (a game writes its own)
src/lib.rs        the demo module: a small player table, movement, server-decided attacks
```

## Rules it follows

- **Clients send what they do, never numbers.** A player attack is `demo_attack_mob(mob_id, skill_id)`: the
  server checks range and cooldown and picks the damage. A game calls `hex::damage_mob()` from its own combat.
- **The tick is internal.** `hex_tick` is a scheduled reducer: clients can't call it.
- **Imports are admin-only.** `hex_import_spawns`, `hex_import_obstacles` and `hex_clear_zone` need the
  publisher (or an identity added with `hex_add_admin`).
- **Taunt and distract are checked.** Range (15 m / 30 m) and cooldown (8 s / 5 s).
- **Mob damage goes through the host.** A landed mob attack calls `host::damage_target`, so the game's own
  blocks, dodges, armour and death rules apply.
- **Clients see a slim row.** `mob_entity` (position, state, HP, target, phase) is public. The AI memory
  (`mob_brain`) and the threat table (`mob_threat`) are private.
- **Statuses + evade.** `host::mob_status` is polled each tick (locked = stun/knockdown, move_mult = slow/root,
  silenced = plain attacks only); the demo host returns no statuses. A mob in the Returning state (leashed or
  lost its target) evades: `damage_mob` returns 0, adds no threat and sends an `evade` action (clients show
  "Evade"), stun/root are ignored while it walks home, and `host::on_mob_returning` lets the game drop its
  DoTs and roots. Hosts may also use the pub helpers `mob_alive`, `mob_evading`, `mob_position`,
  `set_mob_position` (knockback) and `interrupt` (cancel a wind-up).

## AI

The states are Normal (patrol or roam), Alert, Surprised, Attack, Hit (flinch), Flee, Returning, Distracted
and Death.

- **Senses:** a view cone, 360 degrees when alert, and a 3 m hearing radius.
- **Threat:** the mob chases the top-threat target. A taunt makes you top threat.
- **Attack slots:** at most 3 mobs fight one target at a time; the rest hold a little further out.
- **Call for help:** allies within 10 m join when one of them is hit.
- **Telegraphs:** an attack is announced `windup` seconds before it lands (`mob_action` "attack:<anim>").
  A flinch cancels it.
- **Bosses:** movesets cycle in order. Enrage phases add attack speed and damage at an HP threshold.
- **Leash:** a mob that is pulled too far walks home, heals and forgets everyone.
- **Respawn:** a dead mob comes back at its home after the spawn's `respawn_seconds`.
- **Sleeping:** mobs with no target within 75 m do nothing. Bosses never sleep.
- **Movement:** mobs walk around the obstacle boxes exported from Godot and keep 1 m apart.

## Build, publish, import

```bash
cargo build --release --target wasm32-unknown-unknown
spacetime publish -s local hex-demo            # from this folder
# spawns + obstacles exported from Godot (Project > Tools > Export ...):
spacetime call -s local hex-demo hex_import_spawns '""' "$(jq -Rs . ../mob_spawns_export.json)"
spacetime call -s local hex-demo hex_import_obstacles '""' "$(jq -Rs . ../level_obstacles_export.json)"
```

An empty zone argument uses the export's `zone` (the scene root's `hex_zone` meta, else the scene name).
Importing a zone again replaces its spawns, mobs and obstacles.

`Cargo.toml` points at a local SpacetimeDB 2.18 checkout (the same as Old New World). Switch it to
`spacetimedb = "2.18"` once that release is on crates.io.

## Using it in a game module

See `src/hex/host_api.md`. In short:

1. Copy `src/hex/` and add `pub mod hex;`.
2. Write `src/host.rs` with the five hooks.
3. Call `hex::init(ctx)` from your init.
4. Call `hex::damage_mob(...)` where your combat decides a hit on a mob.

Your module must have a `pub struct Vector3 { pub x: f32, pub y: f32, pub z: f32 }` (SpacetimeType, Copy) at the
crate root. The engine reuses it, so the Godot SDK maps positions to native `Vector3`.

All the engine's tables are new, so they can be added to a live database with an in-place publish.
