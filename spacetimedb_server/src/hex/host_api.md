# HexEngine host API

The engine (`hex/`) runs inside YOUR SpacetimeDB 2.x module. It owns the mobs; your module owns the players,
movement and combat. To use it:

1. Copy `hex/` into your module's `src/` and add `pub mod hex;` to `lib.rs`. Your crate root must export a
   `Vector3` (`pub struct Vector3 { pub x: f32, pub y: f32, pub z: f32 }`, SpacetimeType + Copy, e.g.
   `pub use spatial::Vector3;`): the engine reuses it, so the schema has one Vector3 and the Godot SDK maps it to
   a native Vector3.
2. Add a `host` module (`mod host;`, file `src/host.rs`) with the five functions below.
3. Call `hex::init(ctx)` from your `#[reducer(init)]` (starts the 10 Hz tick, seeds the built-in mob types, makes
   the publisher an admin). Publishing an update of an existing module does not re-run `init`: call a one-off admin
   reducer of yours that runs `hex::init` once, or insert the `hex_tick_schedule` row yourself.
4. When your combat code has decided that a player hit a mob, call
   `hex::damage_mob(ctx, attacker, mob_entity_id, amount, threat_mult)`. Never let a client send the amount.
5. Taunts and noises are functions, not reducers: your own skill reducers check who may use them and the
   cooldowns, then call `hex::taunt(ctx, who, mob_id)` (15 m) or `hex::distract(ctx, who, point, radius)`
   (point within 30 m of `who`, radius <= 12).

```rust
use spacetimedb::{Identity, ReducerContext};
use crate::hex::{HexTarget, MobDefinition, MobEntity, Vec3};

/// Everyone the mobs of `zone` may see, chase and hit (players, companions...).
pub fn targets_in_zone(ctx: &ReducerContext, zone: &str) -> Vec<HexTarget>;

/// Zone + position of an identity, for hex::taunt / hex::distract range checks. None = not in the world.
pub fn target_position(ctx: &ReducerContext, id: Identity) -> Option<(String, Vec3)>;

/// A mob's attack landed on `target`: apply YOUR defences (block, dodge frames, armour, buffs) and death.
/// Return the damage really taken.
/// `mob_type` / `skill` name the attack ("attack" or the skill name) so the host can add its statuses.
pub fn damage_target(ctx: &ReducerContext, target: Identity, amount: f32, from: Vec3, mob_entity_id: u64,
                     mob_type: &str, skill: &str) -> f32;

/// The mob's statuses each tick: locked = no action at all (stun/knockdown/stagger), move_mult = speed
/// (0 = rooted), silenced = plain attack only (no skills).
pub fn mob_status(ctx: &ReducerContext, mob_entity_id: u64) -> HostMobStatus;

/// A mob died (killer = whose hit killed it): XP, loot, quests.
pub fn on_mob_killed(ctx: &ReducerContext, mob: &MobEntity, def: &MobDefinition, killer: Option<Identity>);

/// Extra admins (besides the publisher and the hex_admin table) for hex_import_* / hex_clear_zone.
pub fn is_admin(ctx: &ReducerContext, who: Identity) -> bool;
```

## Tables (all new; safe to add to a live module)

| table | public | what |
|---|---|---|
| `mob_definition` | yes | mob types (HP, speeds, sight, attack, wind-up, leash, respawn, boss, flee) |
| `mob_skill_definition` | yes | boss movesets (cycled in `order`) |
| `mob_enrage_definition` | yes | HP-triggered phases (attack speed / damage bonus) |
| `mob_spawn` | yes | spawners per zone (origin, count, radius, waypoints) |
| `mob_entity` | yes | live mobs as clients see them (position, state, HP, target, phase), index `zone` |
| `mob_brain` | no | each mob's AI memory (home, leash anchor, patrol index, wind-up, timers) |
| `mob_action` | yes, event | what a mob just did (alert, attack:<anim> + wind-up, hit, flinch, death...) |
| `obstacle_box` | yes | static boxes per zone the mobs walk around |
| `mob_threat` | no | threat per mob x target |
| `hex_admin`, `hex_tick_schedule` | no | admins, tick |

## Reducers

| reducer | who | what |
|---|---|---|
| `hex_tick` | module only (scheduled) | the AI tick |
| `hex_import_spawns(zone, json)` | admin | replace a zone's spawners + mobs with the Godot export |
| `hex_import_obstacles(zone, json)` | admin | replace a zone's obstacles |
| `hex_clear_zone(zone)` | admin | remove a zone's mobs, spawners, obstacles |
| `hex_add_admin(identity)` | admin | add an admin |


The demo module adds `demo_join`, `demo_move` (speed-checked), `demo_attack_mob(mob_id, skill_id)`,
`demo_taunt`, `demo_distract` (with cooldowns) and `demo_respawn`.

## Client

`mob_action` "attack:<anim>" arrives `windup` seconds before the damage: play the telegraph (anim + ring of
`aoe_radius`) so players can block or dodge. Damage reaches players through your own hit events
(`damage_target` is yours).
