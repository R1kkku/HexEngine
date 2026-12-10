//! The hooks HexEngine needs from the module it runs in (see `hex/host_api.md`). This is the DEMO module's
//! implementation; a game writes its own `host.rs` with the same functions over its own player tables.
use spacetimedb::{Identity, ReducerContext, Table};

use crate::hex::{HostMobStatus, HexTarget, MobDefinition, MobEntity, Vec3};
use crate::{demo_player, loot_event, LootEvent};

/// Everyone mobs of `zone` may see, chase and hit.
pub fn targets_in_zone(ctx: &ReducerContext, zone: &str) -> Vec<HexTarget> {
    ctx.db.demo_player().zone().filter(zone)
        .filter(|p| present(ctx, p))
        .map(|p| HexTarget { id: p.identity, position: p.position, alive: p.hp > 0.0 })
        .collect()
}

/// Zone + position of a player (for hex::taunt / hex::distract range checks). None = not in the world.
pub fn target_position(ctx: &ReducerContext, id: Identity) -> Option<(String, Vec3)> {
    ctx.db.demo_player().identity().find(id).filter(|p| present(ctx, p) && p.hp > 0.0).map(|p| (p.zone, p.position))
}

/// Connected over a WebSocket, or sent a move in the last few seconds (HTTP clients and bots disconnect after
/// every call).
fn present(ctx: &ReducerContext, p: &crate::DemoPlayer) -> bool {
    p.online || crate::hex::since(ctx, p.last_move) < 10.0
}

/// A mob hit `target` for `amount`. The host applies its own defences (block, dodge, armour...) and death.
/// Returns the damage really taken.
pub fn damage_target(ctx: &ReducerContext, target: Identity, amount: f32, _from: Vec3, _mob_entity_id: u64,
                     _mob_type: &str, _skill: &str) -> f32 {
    let Some(mut p) = ctx.db.demo_player().identity().find(target) else { return 0.0 };
    if p.hp <= 0.0 {
        return 0.0;
    }
    let taken = amount.min(p.hp);
    p.hp -= taken;
    ctx.db.demo_player().identity().update(p);
    taken
}

/// Statuses on a mob this tick. The demo has none (no stun / root / slow / silence): a game returns its own.
pub fn mob_status(_ctx: &ReducerContext, _mob_entity_id: u64) -> HostMobStatus {
    HostMobStatus { locked: false, move_mult: 1.0, silenced: false }
}

/// A mob switched to Returning (evade: walking home, immune). A game drops its DoTs / roots on it here.
pub fn on_mob_returning(_ctx: &ReducerContext, _mob_entity_id: u64) {}

/// Rewards when a mob dies (killer = the player whose hit killed it).
pub fn on_mob_killed(ctx: &ReducerContext, mob: &MobEntity, def: &MobDefinition, killer: Option<Identity>) {
    let Some(k) = killer else { return };
    let Some(mut p) = ctx.db.demo_player().identity().find(k) else { return };
    let gold = if def.is_boss { 500 } else { 15 };
    p.xp += def.xp_reward;
    p.gold += gold;
    ctx.db.demo_player().identity().update(p);
    ctx.db.loot_event().insert(LootEvent {
        player: k, mob_entity_id: mob.entity_id, item_name: format!("{} Trophy", def.name), gold, xp: def.xp_reward,
    });
}

/// Extra admins besides the publisher and the hex_admin table (the demo has none).
pub fn is_admin(_ctx: &ReducerContext, _who: Identity) -> bool {
    false
}
