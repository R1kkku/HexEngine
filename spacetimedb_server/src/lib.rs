//! HexEngine demo module: a minimal player table around the HexEngine core (`hex/`), so the demo level can run
//! against a real SpacetimeDB 2.x server. A game keeps its own players and combat and only copies `hex/` +
//! writes a `host.rs` (see `hex/host_api.md`).
//!
//! Server-authoritative on purpose: a client sends WHAT it does (attack mob X with skill Y, move to P); the
//! server checks range, cooldown and speed and decides the damage. No damage number ever comes from a client.
use spacetimedb::{reducer, table, Identity, ReducerContext, SpacetimeType, Table, Timestamp};

pub mod hex;
mod host;

use hex::{since, HexVec, Vec3};

/// World position (metres, Y up). Named Vector3 so the Godot SDK maps it to a native Vector3; HexEngine uses the
/// host's Vector3 (a game already has one).
#[derive(SpacetimeType, Clone, Copy, Debug, PartialEq)]
pub struct Vector3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

/// A demo player.
#[table(accessor = demo_player, public, index(accessor = zone, btree(columns = [zone])))]
pub struct DemoPlayer {
    #[primary_key]
    pub identity: Identity,
    pub name: String,
    pub zone: String,
    pub position: Vec3,
    pub rotation_y: f32,
    pub hp: f32,
    pub max_hp: f32,
    pub xp: u32,
    pub gold: u32,
    pub online: bool,
    pub last_move: Timestamp,
    pub last_attack: Timestamp,
}

/// The demo's taunt / distract cooldowns (a game keeps its own per skill).
#[table(accessor = demo_cooldown)]
pub struct DemoCooldown {
    #[primary_key]
    pub identity: Identity,
    pub last_taunt: Timestamp,
    pub last_distract: Timestamp,
}

const TAUNT_COOLDOWN: f32 = 8.0;
const DISTRACT_COOLDOWN: f32 = 5.0;

fn cooldowns(ctx: &ReducerContext, me: Identity) -> DemoCooldown {
    ctx.db.demo_cooldown().identity().find(me).unwrap_or(DemoCooldown {
        identity: me, last_taunt: Timestamp::UNIX_EPOCH, last_distract: Timestamp::UNIX_EPOCH,
    })
}

fn put_cooldowns(ctx: &ReducerContext, cd: DemoCooldown) {
    if ctx.db.demo_cooldown().identity().find(cd.identity).is_some() {
        ctx.db.demo_cooldown().identity().update(cd);
    } else {
        ctx.db.demo_cooldown().insert(cd);
    }
}

/// Tank taunt: become the mob's top threat (15 m, 8 s cooldown).
#[reducer]
pub fn demo_taunt(ctx: &ReducerContext, mob_entity_id: u64) -> Result<(), String> {
    let mut cd = cooldowns(ctx, ctx.sender());
    if since(ctx, cd.last_taunt) < TAUNT_COOLDOWN {
        return Err("taunt is on cooldown".into());
    }
    hex::taunt(ctx, ctx.sender(), mob_entity_id)?;
    cd.last_taunt = ctx.timestamp;
    put_cooldowns(ctx, cd);
    Ok(())
}

/// Throw a noise: idle mobs near `point` go and look (point within 30 m of you, radius <= 12, 5 s cooldown).
#[reducer]
pub fn demo_distract(ctx: &ReducerContext, point: Vec3, radius: f32) -> Result<(), String> {
    let mut cd = cooldowns(ctx, ctx.sender());
    if since(ctx, cd.last_distract) < DISTRACT_COOLDOWN {
        return Err("distract is on cooldown".into());
    }
    hex::distract(ctx, ctx.sender(), point, radius)?;
    cd.last_distract = ctx.timestamp;
    put_cooldowns(ctx, cd);
    Ok(())
}

/// Loot / XP for one player (event).
#[table(accessor = loot_event, public, event)]
pub struct LootEvent {
    pub player: Identity,
    pub mob_entity_id: u64,
    pub item_name: String,
    pub gold: u32,
    pub xp: u32,
}

const MAX_HP: f32 = 100.0;
/// metres per second a client may move (+ slack for network jitter)
const MAX_SPEED: f32 = 8.0;
const MOVE_SLACK: f32 = 1.0;

/// The demo's attacks: (skill id, damage, range m, cooldown s, threat x).
const ATTACKS: [(&str, f32, f32, f32, f32); 3] = [
    ("basic_attack", 15.0, 3.0, 0.6, 1.0),
    ("heavy_cleave", 40.0, 3.0, 2.0, 3.0),
    ("shield_slam", 10.0, 3.0, 3.0, 4.0),
];

#[reducer(init)]
pub fn init(ctx: &ReducerContext) -> Result<(), String> {
    hex::init(ctx);
    Ok(())
}

#[reducer(client_disconnected)]
pub fn on_disconnect(ctx: &ReducerContext) {
    if let Some(mut p) = ctx.db.demo_player().identity().find(ctx.sender()) {
        p.online = false;
        ctx.db.demo_player().identity().update(p);
    }
}

/// Enter (or re-enter) a zone at `position`.
#[reducer]
pub fn demo_join(ctx: &ReducerContext, name: String, zone: String, position: Vec3) -> Result<(), String> {
    if !position.h_finite() {
        return Err("bad position".into());
    }
    let name: String = name.trim().chars().take(24).collect();
    let me = ctx.sender();
    let row = DemoPlayer {
        identity: me, name: if name.is_empty() { "Adventurer".into() } else { name }, zone, position, rotation_y: 0.0,
        hp: MAX_HP, max_hp: MAX_HP, xp: 0, gold: 0, online: true, last_move: ctx.timestamp,
        last_attack: Timestamp::UNIX_EPOCH,
    };
    match ctx.db.demo_player().identity().find(me) {
        // re-joining the same zone keeps where you are and your HP (no free teleport / revive)
        Some(old) if old.zone == row.zone => {
            ctx.db.demo_player().identity().update(DemoPlayer {
                name: row.name, online: true, last_move: ctx.timestamp, ..old
            });
        }
        Some(old) => {
            ctx.db.demo_player().identity().update(DemoPlayer { xp: old.xp, gold: old.gold, hp: old.hp, ..row });
        }
        None => {
            ctx.db.demo_player().insert(row);
        }
    }
    Ok(())
}

/// Movement report, speed-checked against the time since the last accepted one.
#[reducer]
pub fn demo_move(ctx: &ReducerContext, position: Vec3, rotation_y: f32) -> Result<(), String> {
    let mut p = ctx.db.demo_player().identity().find(ctx.sender()).ok_or("join first")?;
    if !position.h_finite() || !rotation_y.is_finite() {
        return Err("bad position".into());
    }
    if p.hp <= 0.0 {
        return Err("you are dead".into());
    }
    let dt = since(ctx, p.last_move);
    if position.h_dist(&p.position) > MAX_SPEED * dt + MOVE_SLACK {
        return Err("moved too fast".into());
    }
    p.position = position;
    p.rotation_y = rotation_y;
    p.last_move = ctx.timestamp;
    ctx.db.demo_player().identity().update(p);
    Ok(())
}

/// Attack a mob with one of the demo's attacks: the server checks range + cooldown and decides the damage.
#[reducer]
pub fn demo_attack_mob(ctx: &ReducerContext, mob_entity_id: u64, skill_id: String) -> Result<(), String> {
    let mut p = ctx.db.demo_player().identity().find(ctx.sender()).ok_or("join first")?;
    if p.hp <= 0.0 {
        return Err("you are dead".into());
    }
    let (_, dmg, range, cd, threat) = ATTACKS.iter().find(|a| a.0 == skill_id).copied().ok_or("unknown attack")?;
    let mob = ctx.db.mob_entity().entity_id().find(mob_entity_id).ok_or("no such mob")?;
    if mob.zone != p.zone || mob.position.h_dist(&p.position) > range + 0.5 {
        return Err("out of range".into());
    }
    if since(ctx, p.last_attack) < cd {
        return Err("attack on cooldown".into());
    }
    p.last_attack = ctx.timestamp;
    ctx.db.demo_player().identity().update(p);
    hex::damage_mob(ctx, ctx.sender(), mob_entity_id, dmg, threat)?;
    Ok(())
}

/// Back to full HP at the zone's start after dying.
#[reducer]
pub fn demo_respawn(ctx: &ReducerContext, position: Vec3) -> Result<(), String> {
    let mut p = ctx.db.demo_player().identity().find(ctx.sender()).ok_or("join first")?;
    if p.hp > 0.0 || !position.h_finite() {
        return Err("you are alive".into());
    }
    p.hp = p.max_hp;
    p.position = position;
    p.last_move = ctx.timestamp;
    ctx.db.demo_player().identity().update(p);
    Ok(())
}

use hex::mob_entity;
