//! HexEngine server core: server-authoritative mob AI for SpacetimeDB 2.x modules.
//!
//! Drop this folder into your module (`mod hex;`) and give it a `crate::host` module with the hooks listed in
//! `host_api.md` (who the targets are, how a target takes damage, rewards, admins). The engine owns the mobs
//! (tables below, the AI tick, threat); your module owns players and decides every hit on a mob, then reports it
//! with [`damage_mob`]. A client never sends a damage number to the engine.
//!
//! What runs on the server (10 Hz, `hex_tick`, scheduled, callable only by the module itself):
//! - Normal: patrol the spawn's waypoints (loop / ping-pong) or roam inside the spawn radius.
//! - Alert: 360 degree senses for a few seconds after a noise or a lost target.
//! - Surprised: short shock when a target is first spotted (not bosses), then Attack.
//! - Attack: chase the top-threat target, hold position when the target already has `MAX_ATTACKERS` mobs on it
//!   (attack slots, no dogpiling), wind up and land the hit / AoE through `host::damage_target` (so the host's
//!   blocks, dodges, damage reduction and death apply), boss movesets cycle, enrage phases by HP.
//! - Hit: short flinch with an anti-stunlock cooldown. Flee: run from the target under `flee_below` HP.
//! - Returning: leashed (too far from where the fight started) or target lost: walk home ignoring everyone,
//!   heal to full, threat cleared.
//! - Distracted: walk to a noise. Death: wait `respawn_seconds`, respawn at home.
//! Mobs sleep while no target is within `ACTIVATION_RADIUS` of them (bosses never sleep).

pub mod spatial;

use spacetimedb::{reducer, table, Identity, ReducerContext, ScheduleAt, SpacetimeType, Table, TimeDuration, Timestamp};
use serde::Deserialize;
pub use spatial::{from_yaw, vec3, HexVec, Vec3};

// ============================================================================ tuning

/// AI tick rate.
pub const TICK_SECS: f32 = 0.1;
/// Mobs with no target this close sleep (bosses never).
pub const ACTIVATION_RADIUS: f32 = 75.0;
/// At most this many mobs fight one target at once; the rest wait around it.
pub const MAX_ATTACKERS: usize = 3;
/// Targets this close are noticed even outside the view cone.
pub const HEARING_RADIUS: f32 = 3.0;
const SURPRISE_SECS: f32 = 0.6;
const ALERT_SECS: f32 = 5.0;
const FLINCH_SECS: f32 = 0.4;
/// A mob flinches at most once per this long (players can't stunlock it).
const FLINCH_COOLDOWN_SECS: f32 = 1.5;
const FLEE_SECS: f32 = 4.0;
const DISTRACT_SECS: f32 = 4.0;
/// Allies within this radius of a mob that is hit or dies join the fight.
const CALL_FOR_HELP_RADIUS: f32 = 10.0;
/// Mobs keep this far apart.
const SEPARATION: f32 = 1.0;
const OBSTACLE_MARGIN: f32 = 0.6;

// ============================================================================ types

#[derive(SpacetimeType, Clone, Copy, Debug, PartialEq, Eq)]
pub enum MobState {
    Normal,
    Alert,
    Surprised,
    Attack,
    Distracted,
    Hit,
    Flee,
    Returning,
    Death,
}

/// A target the host offers to the mobs of a zone (a player, a companion, ...).
#[derive(Clone, Debug)]
pub struct HexTarget {
    pub id: Identity,
    pub position: Vec3,
    pub alive: bool,
}

// ============================================================================ tables

/// A mob type. Built-ins come from [`seed_definitions`]; the Godot spawner export can add or override types.
#[table(accessor = mob_definition, public)]
pub struct MobDefinition {
    #[primary_key]
    pub mob_type_id: String,
    pub name: String,
    pub max_hp: f32,
    pub patrol_speed: f32,
    pub chase_speed: f32,
    /// sight distance
    pub aggro_radius: f32,
    /// view cone in degrees while Normal (Alert sees all around)
    pub fov_deg: f32,
    pub attack_range: f32,
    pub attack_damage: f32,
    pub attack_cooldown: f32,
    /// seconds between the attack telegraph and the damage (players can block / dodge in between)
    pub attack_windup: f32,
    /// how far from home the mob follows a target before it gives up
    pub leash: f32,
    pub respawn_seconds: f32,
    pub xp_reward: u32,
    pub is_boss: bool,
    /// HP fraction under which it runs away for a few seconds (0 = never)
    pub flee_below: f32,
}

/// A move of a mob type (boss movesets). Attacks cycle through a type's moves in `order`.
#[table(accessor = mob_skill_definition, public, index(accessor = by_type, btree(columns = [mob_type_id])))]
pub struct MobSkillDefinition {
    #[primary_key]
    #[auto_inc]
    pub id: u64,
    pub mob_type_id: String,
    pub order: u32,
    pub skill_id: String,
    pub display_name: String,
    /// animation the clients play (also the action name they receive)
    pub anim_name: String,
    pub damage: f32,
    /// 0 = single target; else everyone within this radius of the mob
    pub aoe_radius: f32,
    pub windup: f32,
}

/// HP-triggered boss phases.
#[table(accessor = mob_enrage_definition, public, index(accessor = by_type, btree(columns = [mob_type_id])))]
pub struct MobEnrageDefinition {
    #[primary_key]
    #[auto_inc]
    pub id: u64,
    pub mob_type_id: String,
    pub phase_index: u32,
    pub phase_name: String,
    /// enters the phase at or below this HP fraction
    pub hp_fraction: f32,
    pub transition_anim: String,
    pub attack_speed_bonus: f32,
    pub damage_bonus: f32,
    pub broadcast_message: String,
}

#[table(accessor = mob_spawn, public, index(accessor = by_zone, btree(columns = [zone])))]
pub struct MobSpawn {
    #[primary_key]
    #[auto_inc]
    pub spawn_id: u64,
    pub zone: String,
    pub mob_type_id: String,
    pub max_hp: f32,
    /// > 0 overrides the type's attack damage / cooldown for this spawner's mobs
    pub attack_damage: f32,
    pub attack_cooldown: f32,
    pub spawn_count: u32,
    pub respawn_seconds: f32,
    pub spawn_radius: f32,
    pub origin: Vec3,
    pub loop_patrol: bool,
    pub waypoints: Vec<Vec3>,
}

/// One live mob, what clients see. Subscribe by zone (`SELECT * FROM mob_entity WHERE zone = '...'`).
#[table(accessor = mob_entity, public, index(accessor = by_zone, btree(columns = [zone])))]
#[derive(Clone, PartialEq)]
pub struct MobEntity {
    #[primary_key]
    #[auto_inc]
    pub entity_id: u64,
    pub zone: String,
    pub mob_type_id: String,
    pub position: Vec3,
    pub rotation_y: f32,
    pub state: MobState,
    pub hp: f32,
    pub max_hp: f32,
    pub target: Option<Identity>,
    pub enrage_phase: u32,
}

/// A mob's private AI memory (not sent to clients).
#[table(accessor = mob_brain)]
#[derive(Clone, PartialEq)]
pub struct MobBrain {
    #[primary_key]
    pub entity_id: u64,
    #[index(btree)]
    pub spawn_id: u64,
    pub home: Vec3,
    /// where the current fight started (leash centre)
    pub anchor: Vec3,
    pub state_since: Timestamp,
    pub waypoint_idx: u32,
    /// +1 / -1 along the waypoints (ping-pong patrols)
    pub waypoint_dir: i32,
    pub roam_point: Option<Vec3>,
    pub last_attack: Timestamp,
    pub last_flinch: Timestamp,
    /// an attack that has been telegraphed and lands at `pending_at` (0 = the type's plain attack)
    pub pending_skill: Option<u64>,
    pub pending_at: Timestamp,
    pub died_at: Timestamp,
    pub distraction_point: Option<Vec3>,
    pub attack_cycle: u32,
}

/// Working copy of a mob (entity + brain); [`load`] / [`save`] move it in and out of the two tables.
#[derive(Clone, PartialEq)]
pub struct Mob {
    pub entity_id: u64,
    pub spawn_id: u64,
    pub zone: String,
    pub mob_type_id: String,
    pub position: Vec3,
    pub rotation_y: f32,
    pub home: Vec3,
    /// where the current fight started (leash centre)
    pub anchor: Vec3,
    pub state: MobState,
    pub state_since: Timestamp,
    pub hp: f32,
    pub max_hp: f32,
    pub target: Option<Identity>,
    pub waypoint_idx: u32,
    pub waypoint_dir: i32,
    pub roam_point: Option<Vec3>,
    pub last_attack: Timestamp,
    pub last_flinch: Timestamp,
    pub pending_skill: Option<u64>,
    pub pending_at: Timestamp,
    pub died_at: Timestamp,
    pub distraction_point: Option<Vec3>,
    pub enrage_phase: u32,
    pub attack_cycle: u32,
}

impl Mob {
    fn join(e: MobEntity, b: MobBrain) -> Mob {
        Mob {
            entity_id: e.entity_id, spawn_id: b.spawn_id, zone: e.zone, mob_type_id: e.mob_type_id,
            position: e.position, rotation_y: e.rotation_y, home: b.home, anchor: b.anchor, state: e.state, state_since: b.state_since,
            hp: e.hp, max_hp: e.max_hp, target: e.target, waypoint_idx: b.waypoint_idx, waypoint_dir: b.waypoint_dir,
            roam_point: b.roam_point, last_attack: b.last_attack, last_flinch: b.last_flinch,
            pending_skill: b.pending_skill, pending_at: b.pending_at, died_at: b.died_at,
            distraction_point: b.distraction_point, enrage_phase: e.enrage_phase, attack_cycle: b.attack_cycle,
        }
    }

    pub fn entity(&self) -> MobEntity {
        MobEntity {
            entity_id: self.entity_id, zone: self.zone.clone(), mob_type_id: self.mob_type_id.clone(),
            position: self.position, rotation_y: self.rotation_y, state: self.state, hp: self.hp, max_hp: self.max_hp,
            target: self.target, enrage_phase: self.enrage_phase,
        }
    }

    fn brain(&self) -> MobBrain {
        MobBrain {
            entity_id: self.entity_id, spawn_id: self.spawn_id, home: self.home, anchor: self.anchor, state_since: self.state_since,
            waypoint_idx: self.waypoint_idx, waypoint_dir: self.waypoint_dir, roam_point: self.roam_point,
            last_attack: self.last_attack, last_flinch: self.last_flinch, pending_skill: self.pending_skill,
            pending_at: self.pending_at, died_at: self.died_at, distraction_point: self.distraction_point,
            attack_cycle: self.attack_cycle,
        }
    }
}

pub fn load(ctx: &ReducerContext, id: u64) -> Option<Mob> {
    let e = ctx.db.mob_entity().entity_id().find(id)?;
    let b = ctx.db.mob_brain().entity_id().find(id)?;
    Some(Mob::join(e, b))
}

fn zone_mobs(ctx: &ReducerContext, zone: &str) -> Vec<Mob> {
    ctx.db.mob_entity().by_zone().filter(zone)
        .filter_map(|e| ctx.db.mob_brain().entity_id().find(e.entity_id).map(|b| Mob::join(e, b)))
        .collect()
}

/// Writes only the tables that changed (clients get a row update only when what they see changed).
fn save(ctx: &ReducerContext, m: &Mob, before: Option<&Mob>) {
    let (e, b) = (m.entity(), m.brain());
    match before {
        Some(old) => {
            if old.entity() != e {
                ctx.db.mob_entity().entity_id().update(e);
            }
            if old.brain() != b {
                ctx.db.mob_brain().entity_id().update(b);
            }
        }
        None => {
            ctx.db.mob_entity().entity_id().update(e);
            ctx.db.mob_brain().entity_id().update(b);
        }
    }
}

fn delete_mob(ctx: &ReducerContext, id: u64) {
    clear_threat(ctx, id);
    ctx.db.mob_entity().entity_id().delete(id);
    ctx.db.mob_brain().entity_id().delete(id);
}

/// Who a mob hates, by how much. Private: clients don't see each other's threat.
#[table(accessor = mob_threat, index(accessor = by_mob_target, btree(columns = [mob_entity_id, target])))]
pub struct MobThreat {
    #[primary_key]
    #[auto_inc]
    pub id: u64,
    #[index(btree)]
    pub mob_entity_id: u64,
    pub target: Identity,
    pub threat: f32,
}

/// What a mob just did, for the clients' animations and effects (event: not stored).
/// action: "alert", "surprised", "attack:<anim>" (the telegraph, `windup` s before damage), "hit", "flinch",
/// "death", "respawn", "flee", "return", "distracted", "enrage:<anim>".
#[table(accessor = mob_action, public, event)]
pub struct MobAction {
    pub mob_entity_id: u64,
    pub zone: String,
    pub action: String,
    pub target: Option<Identity>,
    pub damage: f32,
    pub aoe_radius: f32,
    pub windup: f32,
}

/// Static walls / rocks the mobs walk around (Godot export), per zone.
#[table(accessor = obstacle_box, public, index(accessor = by_zone, btree(columns = [zone])))]
pub struct ObstacleBox {
    #[primary_key]
    #[auto_inc]
    pub obstacle_id: u64,
    pub zone: String,
    pub name: String,
    pub min_x: f32,
    pub max_x: f32,
    pub min_z: f32,
    pub max_z: f32,
    pub height: f32,
}

/// Identities that may import spawns / obstacles (the publisher is added by [`init`]). Private.
#[table(accessor = hex_admin)]
pub struct HexAdmin {
    #[primary_key]
    pub identity: Identity,
}

#[table(accessor = hex_tick_schedule, scheduled(hex_tick))]
pub struct HexTickSchedule {
    #[primary_key]
    #[auto_inc]
    pub scheduled_id: u64,
    pub scheduled_at: ScheduleAt,
}

// ============================================================================ helpers

pub fn secs(s: f32) -> TimeDuration {
    TimeDuration::from_micros((s.max(0.0) * 1e6) as i64)
}

/// a is after b
pub fn later(a: Timestamp, b: Timestamp) -> bool {
    a.time_duration_since(b).map(|d| d.to_micros() > 0).unwrap_or(false)
}

pub fn since(ctx: &ReducerContext, t: Timestamp) -> f32 {
    ctx.timestamp.time_duration_since(t).map(|d| d.to_micros() as f32 / 1e6).unwrap_or(0.0)
}

/// Deterministic 0..1 noise (reducers must be deterministic; no OS randomness).
fn hash01(a: u64, b: i64) -> f32 {
    let mut x = a.wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ (b as u64).wrapping_mul(0xC2B2_AE3D_27D4_EB4F);
    x ^= x >> 31;
    x = x.wrapping_mul(0xBF58_476D_1CE4_E5B9);
    x ^= x >> 29;
    (x >> 40) as f32 / (1u64 << 24) as f32
}

fn is_admin(ctx: &ReducerContext) -> bool {
    ctx.sender() == ctx.database_identity()
        || ctx.db.hex_admin().identity().find(ctx.sender()).is_some()
        || crate::host::is_admin(ctx, ctx.sender())
}

fn action(ctx: &ReducerContext, m: &Mob, what: &str, target: Option<Identity>, damage: f32, aoe: f32, windup: f32) {
    ctx.db.mob_action().insert(MobAction {
        mob_entity_id: m.entity_id, zone: m.zone.clone(), action: what.to_string(), target, damage,
        aoe_radius: aoe, windup,
    });
}

fn set_state(ctx: &ReducerContext, m: &mut Mob, s: MobState) {
    // a fresh fight: the leash is measured from where it started (a patrolling mob may be far from home)
    if matches!(s, MobState::Attack | MobState::Surprised)
        && matches!(m.state, MobState::Normal | MobState::Alert | MobState::Distracted)
    {
        m.anchor = m.position;
    }
    if m.state != s {
        m.state = s;
        m.state_since = ctx.timestamp;
        if s == MobState::Returning {
            crate::host::on_mob_returning(ctx, m.entity_id);   // the host drops its statuses on it (DoTs, roots...)
        }
    }
}

fn avoid_obstacles(mut p: Vec3, obstacles: &[ObstacleBox]) -> Vec3 {
    for o in obstacles {
        let mg = OBSTACLE_MARGIN;
        if p.x >= o.min_x - mg && p.x <= o.max_x + mg && p.z >= o.min_z - mg && p.z <= o.max_z + mg {
            let d = [(p.x - o.min_x).abs(), (o.max_x - p.x).abs(), (p.z - o.min_z).abs(), (o.max_z - p.z).abs()];
            let m = d.iter().cloned().fold(f32::MAX, f32::min);
            if m == d[0] { p.x = o.min_x - mg } else if m == d[1] { p.x = o.max_x + mg }
            else if m == d[2] { p.z = o.min_z - mg } else { p.z = o.max_z + mg }
        }
    }
    p
}

// ============================================================================ threat

pub fn add_threat(ctx: &ReducerContext, mob_id: u64, target: Identity, amount: f32) {
    match ctx.db.mob_threat().by_mob_target().filter((&mob_id, &target)).next() {
        Some(mut t) => {
            t.threat += amount;
            ctx.db.mob_threat().id().update(t);
        }
        None => {
            ctx.db.mob_threat().insert(MobThreat { id: 0, mob_entity_id: mob_id, target, threat: amount });
        }
    }
}

fn clear_threat(ctx: &ReducerContext, mob_id: u64) {
    for t in ctx.db.mob_threat().mob_entity_id().filter(mob_id).collect::<Vec<_>>() {
        ctx.db.mob_threat().id().delete(t.id);
    }
}

/// Highest-threat target that is alive in the mob's zone.
fn top_threat<'a>(ctx: &ReducerContext, mob_id: u64, targets: &'a [HexTarget]) -> Option<&'a HexTarget> {
    let mut best: Option<(&HexTarget, f32)> = None;
    for t in ctx.db.mob_threat().mob_entity_id().filter(mob_id) {
        if let Some(tg) = targets.iter().find(|x| x.id == t.target && x.alive) {
            if best.map(|(_, v)| t.threat > v).unwrap_or(true) {
                best = Some((tg, t.threat));
            }
        }
    }
    best.map(|(t, _)| t)
}

// ============================================================================ setup

/// Built-in mob types (insert or replace). Call it from your module's init (done by [`init`]).
pub fn seed_definitions(ctx: &ReducerContext) {
    let defs = [
        ("goblin_warrior", "Goblin Warrior", 80.0, 2.8, 4.8, 12.0, 2.0, 12.0, 2.0, 25.0, 45, false, 0.0),
        ("forest_wolf", "Forest Wolf", 60.0, 3.5, 6.2, 15.0, 2.2, 18.0, 1.6, 20.0, 30, false, 0.2),
        ("orc_berserker", "Orc Berserker", 240.0, 2.2, 4.2, 14.0, 2.5, 35.0, 2.8, 45.0, 90, false, 0.0),
        ("boss_dragon_warlord", "Dragon Warlord Ignis", 5000.0, 3.0, 5.5, 25.0, 4.0, 65.0, 2.2, 120.0, 1500, true, 0.0),
    ];
    for (id, name, hp, ps, cs, aggro, range, dmg, cd, respawn, xp, boss, flee) in defs {
        if ctx.db.mob_definition().mob_type_id().find(&id.to_string()).is_some() {
            continue;
        }
        ctx.db.mob_definition().insert(MobDefinition {
            mob_type_id: id.into(), name: name.into(), max_hp: hp, patrol_speed: ps, chase_speed: cs,
            aggro_radius: aggro, fov_deg: if boss { 360.0 } else { 120.0 }, attack_range: range, attack_damage: dmg,
            attack_cooldown: cd, attack_windup: if boss { 0.8 } else { 0.45 }, leash: aggro * if boss { 3.0 } else { 2.5 },
            respawn_seconds: respawn, xp_reward: xp, is_boss: boss, flee_below: flee,
        });
    }
}


/// Call from your module's `#[reducer(init)]`: starts the 10 Hz tick, seeds the built-in types and makes the
/// publisher an admin.
pub fn init(ctx: &ReducerContext) {
    if ctx.db.hex_tick_schedule().count() == 0 {
        ctx.db.hex_tick_schedule().insert(HexTickSchedule {
            scheduled_id: 0,
            scheduled_at: ScheduleAt::Interval(secs(TICK_SECS)),
        });
    }
    seed_definitions(ctx);
    if ctx.db.hex_admin().identity().find(ctx.sender()).is_none() {
        ctx.db.hex_admin().insert(HexAdmin { identity: ctx.sender() });
    }
}

// ============================================================================ import (Godot exporters)

fn d_windup() -> f32 { 0.45 }

#[derive(Deserialize, Clone, Copy)]
struct JVec {
    x: f32,
    #[serde(default)]
    y: f32,
    z: f32,
}

impl From<JVec> for Vec3 {
    fn from(v: JVec) -> Vec3 {
        vec3(v.x, v.y, v.z)
    }
}

#[derive(Deserialize)]
struct SkillImport {
    skill_id: String,
    #[serde(default)]
    display_name: String,
    anim_name: String,
    damage: f32,
    #[serde(default)]
    aoe_radius: f32,
    #[serde(default = "d_windup")]
    windup: f32,
}

#[derive(Deserialize)]
struct EnrageImport {
    phase_index: u32,
    #[serde(default)]
    phase_name: String,
    hp_fraction: f32,
    #[serde(default)]
    transition_anim: String,
    #[serde(default)]
    attack_speed_bonus: f32,
    #[serde(default)]
    damage_bonus: f32,
    #[serde(default)]
    broadcast_message: String,
}

#[derive(Deserialize)]
struct SpawnerImport {
    mob_type_id: String,
    #[serde(default)]
    max_hp: Option<f32>,
    #[serde(default)]
    attack_damage: Option<f32>,
    #[serde(default)]
    attack_cooldown: Option<f32>,
    spawn_count: u32,
    respawn_seconds: f32,
    spawn_radius: f32,
    position: JVec,
    #[serde(default)]
    loop_patrol: bool,
    #[serde(default)]
    waypoints: Vec<JVec>,
    #[serde(default)]
    is_boss: bool,
    #[serde(default)]
    moveset: Vec<SkillImport>,
    #[serde(default)]
    enrage_phases: Vec<EnrageImport>,
    /// Only used when the spawner creates a new mob type (unknown mob_type_id): shown name and movement.
    #[serde(default)]
    display_name: Option<String>,
    #[serde(default)]
    patrol_speed: Option<f32>,
    #[serde(default)]
    chase_speed: Option<f32>,
    #[serde(default)]
    aggro_radius: Option<f32>,
    #[serde(default)]
    attack_range: Option<f32>,
    #[serde(default)]
    attack_windup: Option<f32>,
}

#[derive(Deserialize)]
struct SpawnersRoot {
    #[serde(default)]
    zone: String,
    spawners: Vec<SpawnerImport>,
}

#[derive(Deserialize)]
struct ObstacleImport {
    name: String,
    min_x: f32,
    max_x: f32,
    min_z: f32,
    max_z: f32,
    #[serde(default)]
    height: f32,
}

#[derive(Deserialize)]
struct ObstaclesRoot {
    #[serde(default)]
    zone: String,
    obstacles: Vec<ObstacleImport>,
}

const MAX_SPAWN_COUNT: u32 = 50;

/// Replaces a zone's spawns (and their mobs) with the Godot export `Project > Tools > Export Spawners`. Admin only.
#[reducer]
pub fn hex_import_spawns(ctx: &ReducerContext, zone: String, spawns_json: String) -> Result<(), String> {
    if !is_admin(ctx) {
        return Err("hex_import_spawns: admins only".into());
    }
    let root: SpawnersRoot = serde_json::from_str(&spawns_json).map_err(|e| format!("spawn json: {e}"))?;
    let zone = if zone.is_empty() { root.zone.clone() } else { zone };
    if zone.trim().is_empty() {
        return Err("hex_import_spawns: no zone".into());
    }
    clear_zone_spawns(ctx, &zone);
    for it in root.spawners {
        let origin: Vec3 = it.position.into();
        let waypoints: Vec<Vec3> = it.waypoints.iter().map(|w| (*w).into()).collect();
        if !origin.h_finite() || waypoints.iter().any(|w| !w.h_finite()) {
            return Err(format!("{}: position is not a number", it.mob_type_id));
        }
        // an unknown type is created from the spawner; a known type keeps its numbers (the spawner's HP / damage /
        // cooldown go on the spawn row, so two spawners of one type don't overwrite each other)
        let pos = |v: Option<f32>| v.filter(|x| x.is_finite() && *x > 0.0);
        let def = match ctx.db.mob_definition().mob_type_id().find(&it.mob_type_id) {
            Some(d) => d,
            None => {
                let boss = it.is_boss;
                let d = MobDefinition {
                    mob_type_id: it.mob_type_id.clone(),
                    name: it.display_name.clone().map(|n| n.trim().chars().take(40).collect::<String>())
                        .filter(|n| !n.is_empty()).unwrap_or_else(|| it.mob_type_id.replace('_', " ")),
                    max_hp: pos(it.max_hp).unwrap_or(100.0),
                    patrol_speed: pos(it.patrol_speed).unwrap_or(2.5).min(12.0),
                    chase_speed: pos(it.chase_speed).unwrap_or(4.5).min(12.0),
                    aggro_radius: pos(it.aggro_radius).unwrap_or(12.0).min(60.0),
                    fov_deg: if boss { 360.0 } else { 120.0 },
                    attack_range: pos(it.attack_range).unwrap_or(if boss { 4.0 } else { 2.0 }).min(20.0),
                    attack_damage: pos(it.attack_damage).unwrap_or(20.0),
                    attack_cooldown: pos(it.attack_cooldown).unwrap_or(2.0).max(0.3),
                    attack_windup: pos(it.attack_windup).unwrap_or(if boss { 0.8 } else { 0.45 }).min(5.0),
                    leash: if boss { 60.0 } else { 30.0 },
                    respawn_seconds: 30.0, xp_reward: if boss { 1000 } else { 50 }, is_boss: boss, flee_below: 0.0,
                };
                ctx.db.mob_definition().insert(d)
            }
        };
        let max_hp = pos(it.max_hp).unwrap_or(def.max_hp);
        let type_id = def.mob_type_id.clone();
        if !it.moveset.is_empty() {
            for s in ctx.db.mob_skill_definition().by_type().filter(&type_id).collect::<Vec<_>>() {
                ctx.db.mob_skill_definition().id().delete(s.id);
            }
            for (i, s) in it.moveset.into_iter().enumerate() {
                ctx.db.mob_skill_definition().insert(MobSkillDefinition {
                    id: 0, mob_type_id: type_id.clone(), order: i as u32, skill_id: s.skill_id,
                    display_name: s.display_name, anim_name: s.anim_name, damage: s.damage.max(0.0),
                    aoe_radius: s.aoe_radius.clamp(0.0, 40.0), windup: s.windup.clamp(0.0, 5.0),
                });
            }
        }
        if !it.enrage_phases.is_empty() {
            for e in ctx.db.mob_enrage_definition().by_type().filter(&type_id).collect::<Vec<_>>() {
                ctx.db.mob_enrage_definition().id().delete(e.id);
            }
            for e in it.enrage_phases {
                ctx.db.mob_enrage_definition().insert(MobEnrageDefinition {
                    id: 0, mob_type_id: type_id.clone(), phase_index: e.phase_index, phase_name: e.phase_name,
                    hp_fraction: e.hp_fraction.clamp(0.0, 1.0), transition_anim: e.transition_anim,
                    attack_speed_bonus: e.attack_speed_bonus.max(0.0), damage_bonus: e.damage_bonus.max(0.0),
                    broadcast_message: e.broadcast_message,
                });
            }
        }
        let count = it.spawn_count.min(MAX_SPAWN_COUNT);
        let sp = ctx.db.mob_spawn().insert(MobSpawn {
            spawn_id: 0, zone: zone.clone(), mob_type_id: type_id.clone(), max_hp,
            attack_damage: pos(it.attack_damage).unwrap_or(0.0),
            attack_cooldown: pos(it.attack_cooldown).map(|c| c.max(0.3)).unwrap_or(0.0), spawn_count: count,
            respawn_seconds: it.respawn_seconds.max(1.0), spawn_radius: it.spawn_radius.max(0.0), origin,
            loop_patrol: it.loop_patrol, waypoints,
        });
        for i in 0..count {
            let home = spawn_point(&sp, i);
            let e = ctx.db.mob_entity().insert(MobEntity {
                entity_id: 0, zone: zone.clone(), mob_type_id: type_id.clone(), position: home, rotation_y: 0.0,
                state: MobState::Normal, hp: max_hp, max_hp, target: None, enrage_phase: 0,
            });
            ctx.db.mob_brain().insert(MobBrain {
                entity_id: e.entity_id, spawn_id: sp.spawn_id, home, anchor: home, state_since: ctx.timestamp, waypoint_idx: 0,
                waypoint_dir: 1, roam_point: None, last_attack: Timestamp::UNIX_EPOCH,
                last_flinch: Timestamp::UNIX_EPOCH, pending_skill: None, pending_at: Timestamp::UNIX_EPOCH,
                died_at: Timestamp::UNIX_EPOCH, distraction_point: None, attack_cycle: 0,
            });
        }
    }
    log::info!("hex: zone '{zone}' has {} mobs", ctx.db.mob_entity().by_zone().filter(&zone).count());
    Ok(())
}

/// Spawn i's home: a ring around the origin.
fn spawn_point(sp: &MobSpawn, i: u32) -> Vec3 {
    if sp.spawn_count <= 1 || sp.spawn_radius <= 0.0 {
        return sp.origin;
    }
    let a = i as f32 / sp.spawn_count as f32 * std::f32::consts::TAU;
    let r = sp.spawn_radius * 0.5;
    vec3(sp.origin.x + a.cos() * r, sp.origin.y, sp.origin.z + a.sin() * r)
}

fn clear_zone_spawns(ctx: &ReducerContext, zone: &str) {
    for m in ctx.db.mob_entity().by_zone().filter(zone).collect::<Vec<_>>() {
        delete_mob(ctx, m.entity_id);
    }
    for s in ctx.db.mob_spawn().by_zone().filter(zone).collect::<Vec<_>>() {
        ctx.db.mob_spawn().spawn_id().delete(s.spawn_id);
    }
}

/// Replaces a zone's obstacles with the Godot export `Project > Tools > Export Level Obstacles`. Admin only.
#[reducer]
pub fn hex_import_obstacles(ctx: &ReducerContext, zone: String, obstacles_json: String) -> Result<(), String> {
    if !is_admin(ctx) {
        return Err("hex_import_obstacles: admins only".into());
    }
    let root: ObstaclesRoot = serde_json::from_str(&obstacles_json).map_err(|e| format!("obstacle json: {e}"))?;
    let zone = if zone.is_empty() { root.zone.clone() } else { zone };
    if zone.trim().is_empty() {
        return Err("hex_import_obstacles: no zone".into());
    }
    for o in ctx.db.obstacle_box().by_zone().filter(&zone).collect::<Vec<_>>() {
        ctx.db.obstacle_box().obstacle_id().delete(o.obstacle_id);
    }
    for o in root.obstacles {
        if ![o.min_x, o.max_x, o.min_z, o.max_z, o.height].iter().all(|v| v.is_finite()) {
            continue;
        }
        ctx.db.obstacle_box().insert(ObstacleBox {
            obstacle_id: 0, zone: zone.clone(), name: o.name, min_x: o.min_x.min(o.max_x), max_x: o.max_x.max(o.min_x),
            min_z: o.min_z.min(o.max_z), max_z: o.max_z.max(o.min_z), height: o.height,
        });
    }
    Ok(())
}

/// Removes a zone's spawns, mobs and obstacles. Admin only.
#[reducer]
pub fn hex_clear_zone(ctx: &ReducerContext, zone: String) -> Result<(), String> {
    if !is_admin(ctx) {
        return Err("hex_clear_zone: admins only".into());
    }
    clear_zone_spawns(ctx, &zone);
    for o in ctx.db.obstacle_box().by_zone().filter(&zone).collect::<Vec<_>>() {
        ctx.db.obstacle_box().obstacle_id().delete(o.obstacle_id);
    }
    Ok(())
}

/// Adds another admin (admins only).
#[reducer]
pub fn hex_add_admin(ctx: &ReducerContext, identity: Identity) -> Result<(), String> {
    if !is_admin(ctx) {
        return Err("hex_add_admin: admins only".into());
    }
    if ctx.db.hex_admin().identity().find(identity).is_none() {
        ctx.db.hex_admin().insert(HexAdmin { identity });
    }
    Ok(())
}

// ============================================================================ player-facing API

/// The host calls this after IT has decided a hit on a mob (range, cooldown, damage caps...). Returns the damage
/// dealt. `threat_mult` scales the threat (tanks > 1). Hitting a mob alerts it and its allies nearby.
pub fn damage_mob(ctx: &ReducerContext, attacker: Identity, mob_id: u64, amount: f32, threat_mult: f32) -> Result<f32, String> {
    let mut m = load(ctx, mob_id).ok_or("no such mob")?;
    if m.state == MobState::Death {
        return Ok(0.0);
    }
    if !amount.is_finite() || amount < 0.0 {
        return Err("bad damage".into());
    }
    // walking home (leashed / lost its target): evades everything, no threat, so it can't be kited and farmed
    if m.state == MobState::Returning {
        action(ctx, &m, "evade", Some(attacker), 0.0, 0.0, 0.0);
        return Ok(0.0);
    }
    let dealt = amount.min(m.hp);
    m.hp -= dealt;
    add_threat(ctx, mob_id, attacker, dealt.max(1.0) * threat_mult.max(0.0));
    if m.hp <= 0.0 {
        m.hp = 0.0;
        set_state(ctx, &mut m, MobState::Death);
        m.died_at = ctx.timestamp;
        m.target = None;
        m.pending_skill = None;
        action(ctx, &m, "death", Some(attacker), dealt, 0.0, 0.0);
        call_for_help(ctx, &m, attacker);
        let def = ctx.db.mob_definition().mob_type_id().find(&m.mob_type_id);
        let mob = m.entity();
        save(ctx, &m, None);
        clear_threat(ctx, mob_id);
        if let Some(d) = def {
            crate::host::on_mob_killed(ctx, &mob, &d, Some(attacker));
        }
        return Ok(dealt);
    }
    action(ctx, &m, "hit", Some(attacker), dealt, 0.0, 0.0);
    // flinch (not bosses, not while returning home, at most once per FLINCH_COOLDOWN_SECS)
    let boss = ctx.db.mob_definition().mob_type_id().find(&m.mob_type_id).map(|d| d.is_boss).unwrap_or(false);
    match m.state {
        MobState::Returning | MobState::Flee => {}
        _ if !boss && since(ctx, m.last_flinch) >= FLINCH_COOLDOWN_SECS => {
            m.last_flinch = ctx.timestamp;
            m.pending_skill = None;               // a flinch interrupts the wind-up
            set_state(ctx, &mut m, MobState::Hit);
            action(ctx, &m, "flinch", Some(attacker), 0.0, 0.0, 0.0);
        }
        MobState::Normal | MobState::Alert | MobState::Distracted | MobState::Surprised => {
            set_state(ctx, &mut m, MobState::Attack);
        }
        _ => {}
    }
    if m.target.is_none() {
        m.target = Some(attacker);
    }
    call_for_help(ctx, &m, attacker);
    save(ctx, &m, None);
    Ok(dealt)
}

/// Nearby idle allies of the same zone join the fight against `attacker`.
fn call_for_help(ctx: &ReducerContext, m: &Mob, attacker: Identity) {
    for mut o in zone_mobs(ctx, &m.zone) {
        if o.entity_id == m.entity_id || o.position.h_dist(&m.position) > CALL_FOR_HELP_RADIUS {
            continue;
        }
        if matches!(o.state, MobState::Normal | MobState::Alert | MobState::Distracted) {
            add_threat(ctx, o.entity_id, attacker, 1.0);
            o.target = Some(attacker);
            set_state(ctx, &mut o, MobState::Attack);
            action(ctx, &o, "alert", Some(attacker), 0.0, 0.0, 0.0);
            save(ctx, &o, None);
        }
    }
}


/// Taunt range (m). Cooldowns are the host's (they depend on its classes / skills).
pub const TAUNT_RANGE: f32 = 15.0;

/// Taunt: `who` becomes the mob's top threat (x1.5 of the current top + 50). Checks zone and range; the host
/// decides who may taunt and how often, then calls this from its own skill reducer.
pub fn taunt(ctx: &ReducerContext, who: Identity, mob_id: u64) -> Result<(), String> {
    let (zone, pos) = crate::host::target_position(ctx, who).ok_or("you are not in the world")?;
    let mut m = load(ctx, mob_id).ok_or("no such mob")?;
    if m.zone != zone || m.state == MobState::Death || m.position.h_dist(&pos) > TAUNT_RANGE {
        return Err("that mob is out of reach".into());
    }
    let top = ctx.db.mob_threat().mob_entity_id().filter(mob_id).map(|t| t.threat).fold(0.0, f32::max);
    let mine = ctx.db.mob_threat().by_mob_target().filter((&mob_id, &who)).next().map(|t| t.threat).unwrap_or(0.0);
    add_threat(ctx, mob_id, who, (top * 1.5 + 50.0 - mine).max(0.0));
    m.target = Some(who);
    if m.state != MobState::Returning {
        set_state(ctx, &mut m, MobState::Attack);
    }
    action(ctx, &m, "alert", Some(who), 0.0, 0.0, 0.0);
    save(ctx, &m, None);
    Ok(())
}

pub const DISTRACT_MAX_RANGE: f32 = 30.0;
pub const DISTRACT_MAX_RADIUS: f32 = 12.0;

/// A noise at `point` (thrown rock...) made by `who`: idle mobs within `radius` walk over to look. Bosses ignore
/// it. Checks the point is within DISTRACT_MAX_RANGE of `who`. Returns how many mobs reacted.
pub fn distract(ctx: &ReducerContext, who: Identity, point: Vec3, radius: f32) -> Result<u32, String> {
    let (zone, pos) = crate::host::target_position(ctx, who).ok_or("you are not in the world")?;
    if !point.h_finite() || point.h_dist(&pos) > DISTRACT_MAX_RANGE {
        return Err("too far away".into());
    }
    let r = if radius.is_finite() { radius.clamp(0.0, DISTRACT_MAX_RADIUS) } else { 0.0 };
    let mut n = 0;
    for mut m in zone_mobs(ctx, &zone) {
        let boss = ctx.db.mob_definition().mob_type_id().find(&m.mob_type_id).map(|d| d.is_boss).unwrap_or(false);
        if boss || !matches!(m.state, MobState::Normal | MobState::Alert) || m.position.h_dist(&point) > r {
            continue;
        }
        m.distraction_point = Some(point);
        set_state(ctx, &mut m, MobState::Distracted);
        action(ctx, &m, "distracted", None, 0.0, 0.0, 0.0);
        save(ctx, &m, None);
        n += 1;
    }
    Ok(n)
}

// ============================================================================ the AI tick

#[reducer]
pub fn hex_tick(ctx: &ReducerContext, _s: HexTickSchedule) -> Result<(), String> {
    if ctx.sender() != ctx.database_identity() {
        return Err("hex_tick is internal".into());
    }
    let mut zones: Vec<String> = ctx.db.mob_entity().iter().map(|m| m.zone).collect();
    zones.sort();
    zones.dedup();
    for zone in zones {
        tick_zone(ctx, &zone);
    }
    Ok(())
}

fn tick_zone(ctx: &ReducerContext, zone: &str) {
    let targets = crate::host::targets_in_zone(ctx, zone);
    let obstacles: Vec<ObstacleBox> = ctx.db.obstacle_box().by_zone().filter(zone).collect();
    let mobs: Vec<Mob> = zone_mobs(ctx, zone);
    // attack slots: who already has mobs on them (from last tick's positions)
    let mut engaged: Vec<(Identity, u64)> = Vec::new();
    for m in &mobs {
        if m.state == MobState::Attack {
            if let Some(t) = m.target {
                if let (Some(tg), Some(d)) = (targets.iter().find(|x| x.id == t),
                                              ctx.db.mob_definition().mob_type_id().find(&m.mob_type_id)) {
                    if m.position.h_dist(&tg.position) <= d.attack_range + 0.75 {
                        engaged.push((t, m.entity_id));
                    }
                }
            }
        }
    }
    let positions: Vec<(u64, Vec3)> = mobs.iter().filter(|m| m.state != MobState::Death)
        .map(|m| (m.entity_id, m.position)).collect();
    for m in mobs {
        let Some(mut def) = ctx.db.mob_definition().mob_type_id().find(&m.mob_type_id) else { continue };
        if let Some(sp) = ctx.db.mob_spawn().spawn_id().find(m.spawn_id) {
            if sp.attack_damage > 0.0 { def.attack_damage = sp.attack_damage; }
            if sp.attack_cooldown > 0.0 { def.attack_cooldown = sp.attack_cooldown; }
        }
        tick_mob(ctx, m, &def, &targets, &obstacles, &engaged, &positions);
    }
}

fn tick_mob(ctx: &ReducerContext, mut m: Mob, def: &MobDefinition, targets: &[HexTarget],
            obstacles: &[ObstacleBox], engaged: &[(Identity, u64)], positions: &[(u64, Vec3)]) {
    let before = m.clone();
    let dt = TICK_SECS;
    let in_state = since(ctx, m.state_since);

    if m.state == MobState::Death {
        let spawn_secs = ctx.db.mob_spawn().spawn_id().find(m.spawn_id).map(|s| s.respawn_seconds).unwrap_or(def.respawn_seconds);
        if since(ctx, m.died_at) >= spawn_secs {
            m.hp = m.max_hp;
            m.position = m.home;
            m.target = None;
            m.enrage_phase = 0;
            m.attack_cycle = 0;
            m.pending_skill = None;
            m.distraction_point = None;
            set_state(ctx, &mut m, MobState::Normal);
            clear_threat(ctx, m.entity_id);
            action(ctx, &m, "respawn", None, 0.0, 0.0, 0.0);
            save(ctx, &m, Some(&before));
        }
        return;
    }

    // sleep: nothing to do far from every target
    if matches!(m.state, MobState::Normal) && !def.is_boss
        && !targets.iter().any(|t| t.alive && t.position.h_dist(&m.position) <= ACTIVATION_RADIUS)
    {
        return;
    }

    // host statuses (2026-12-10): stunned / staggered / knocked down = nothing this tick (wind-up lost), rooted =
    // no walking, slowed = slower, silenced = plain attacks only
    let mut hs = crate::host::mob_status(ctx, m.entity_id);
    if m.state == MobState::Returning {
        // nothing stops the walk home (a stun / root can't pin it away from its spawn)
        hs.locked = false;
        hs.move_mult = 1.0;
    }
    if hs.locked {
        m.pending_skill = None;
        if m != before {
            save(ctx, &m, Some(&before));
        }
        return;
    }
    let dt = dt * hs.move_mult.clamp(0.0, 2.0);

    // enrage phases (highest phase whose HP threshold is reached)
    let frac = if m.max_hp > 0.0 { m.hp / m.max_hp } else { 1.0 };
    let phases: Vec<MobEnrageDefinition> = ctx.db.mob_enrage_definition().by_type().filter(&m.mob_type_id).collect();
    if let Some(p) = phases.iter().filter(|p| frac <= p.hp_fraction && p.phase_index > m.enrage_phase)
        .max_by_key(|p| p.phase_index)
    {
        m.enrage_phase = p.phase_index;
        let anim = if p.transition_anim.is_empty() { "enrage".to_string() } else { p.transition_anim.clone() };
        action(ctx, &m, &format!("enrage:{anim}"), m.target, 0.0, 0.0, 0.0);
    }
    let phase = phases.iter().find(|p| p.phase_index == m.enrage_phase);
    let speed_bonus = phase.map(|p| p.attack_speed_bonus).unwrap_or(0.0);
    let dmg_bonus = phase.map(|p| p.damage_bonus).unwrap_or(0.0);

    let home_dist = m.position.h_dist(&m.home);
    match m.state {
        MobState::Death => {}
        MobState::Hit => {
            if in_state >= FLINCH_SECS {
                set_state(ctx, &mut m, MobState::Attack);
            }
        }
        MobState::Surprised => {
            if in_state >= SURPRISE_SECS {
                set_state(ctx, &mut m, MobState::Attack);
            }
        }
        MobState::Distracted => {
            match m.distraction_point {
                Some(p) if in_state < DISTRACT_SECS => {
                    if m.position.h_dist(&p) > 1.0 {
                        walk(&mut m, &p, def.patrol_speed * dt, obstacles, positions);
                    }
                }
                _ => {
                    m.distraction_point = None;
                    set_state(ctx, &mut m, MobState::Alert);
                }
            }
            look_for_targets(ctx, &mut m, def, targets, true);
        }
        MobState::Flee => {
            let from = m.target.and_then(|t| targets.iter().find(|x| x.id == t)).map(|t| t.position);
            if in_state >= FLEE_SECS || from.is_none() {
                set_state(ctx, &mut m, MobState::Attack);
            } else if let Some(f) = from {
                let away = vec3(m.position.x * 2.0 - f.x, m.position.y, m.position.z * 2.0 - f.z);
                walk(&mut m, &away, def.chase_speed * dt, obstacles, positions);
            }
        }
        MobState::Returning => {
            m.pending_skill = None;
            if home_dist <= 1.0 {
                m.hp = m.max_hp;
                m.target = None;
                clear_threat(ctx, m.entity_id);
                set_state(ctx, &mut m, MobState::Normal);
            } else {
                let home = m.home;
                walk(&mut m, &home, def.chase_speed * 1.2 * dt, obstacles, positions);
                // heals while walking home (back to full in about 5 s)
                m.hp = (m.hp + m.max_hp * 0.2 * dt).min(m.max_hp);
            }
        }
        MobState::Attack => attack(ctx, &mut m, def, targets, obstacles, engaged, positions, speed_bonus, dmg_bonus,
                                   hs.move_mult.clamp(0.0, 2.0), hs.silenced),
        MobState::Normal | MobState::Alert => {
            if m.state == MobState::Alert && in_state >= ALERT_SECS {
                set_state(ctx, &mut m, MobState::Normal);
            }
            let alert = m.state == MobState::Alert;
            if !look_for_targets(ctx, &mut m, def, targets, alert) {
                patrol(ctx, &mut m, def, obstacles, positions, hs.move_mult.clamp(0.0, 2.0));
            }
        }
    }

    if m != before {
        save(ctx, &m, Some(&before));
    }
}

/// Sight (cone, or all around when alert) and hearing; a spotted target starts the fight. true = found one.
fn look_for_targets(ctx: &ReducerContext, m: &mut Mob, def: &MobDefinition, targets: &[HexTarget], alert: bool) -> bool {
    let fwd = from_yaw(m.rotation_y);
    let fov = if alert { 360.0 } else { def.fov_deg };
    let seen = targets.iter().filter(|t| t.alive)
        .filter(|t| {
            let d = m.position.h_dist(&t.position);
            d <= HEARING_RADIUS || (d <= def.aggro_radius && (fov >= 360.0 || m.position.h_in_cone(&fwd, &t.position, fov, def.aggro_radius)))
        })
        .min_by(|a, b| a.position.h_dist(&m.position).total_cmp(&b.position.h_dist(&m.position)));
    let Some(t) = seen else { return false };
    m.target = Some(t.id);
    m.rotation_y = m.position.h_yaw_to(&t.position);
    add_threat(ctx, m.entity_id, t.id, 1.0);
    if def.is_boss {
        set_state(ctx, m, MobState::Attack);
        action(ctx, m, "alert", Some(t.id), 0.0, 0.0, 0.0);
    } else {
        set_state(ctx, m, MobState::Surprised);
        action(ctx, m, "surprised", Some(t.id), 0.0, 0.0, 0.0);
    }
    true
}

fn patrol(ctx: &ReducerContext, m: &mut Mob, def: &MobDefinition, obstacles: &[ObstacleBox], positions: &[(u64, Vec3)],
          move_mult: f32) {
    let Some(sp) = ctx.db.mob_spawn().spawn_id().find(m.spawn_id) else { return };
    let dt = TICK_SECS * move_mult;
    if !sp.waypoints.is_empty() {
        let n = sp.waypoints.len() as i64;
        let idx = (m.waypoint_idx as i64).clamp(0, n - 1) as usize;
        let wp = sp.waypoints[idx];
        if m.position.h_dist(&wp) <= 1.0 {
            let mut next = idx as i64 + m.waypoint_dir as i64;
            if next >= n || next < 0 {
                if sp.loop_patrol {
                    next = next.rem_euclid(n);
                } else {
                    m.waypoint_dir = -m.waypoint_dir;
                    next = (idx as i64 + m.waypoint_dir as i64).clamp(0, n - 1);
                }
            }
            m.waypoint_idx = next as u32;
        } else {
            walk(m, &wp, def.patrol_speed * dt, obstacles, positions);
        }
        return;
    }
    if sp.spawn_radius <= 0.0 {
        return;
    }
    // roam: a fresh point inside the spawn circle, a short rest on arrival
    match m.roam_point {
        Some(p) if m.position.h_dist(&p) > 0.8 => walk(m, &p, def.patrol_speed * 0.6 * dt, obstacles, positions),
        Some(_) => {
            m.roam_point = None;
            m.state_since = ctx.timestamp;
        }
        None => {
            if since(ctx, m.state_since) >= 3.0 + 4.0 * hash01(m.entity_id, ctx.timestamp.to_micros_since_unix_epoch() / 1_000_000) {
                let seed = ctx.timestamp.to_micros_since_unix_epoch();
                let a = hash01(m.entity_id, seed) * std::f32::consts::TAU;
                let r = sp.spawn_radius * hash01(m.entity_id ^ 0x55, seed).sqrt();
                m.roam_point = Some(vec3(m.home.x + a.cos() * r, m.home.y, m.home.z + a.sin() * r));
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn attack(ctx: &ReducerContext, m: &mut Mob, def: &MobDefinition, targets: &[HexTarget], obstacles: &[ObstacleBox],
          engaged: &[(Identity, u64)], positions: &[(u64, Vec3)], speed_bonus: f32, dmg_bonus: f32,
          move_mult: f32, silenced: bool) {
    let dt = TICK_SECS * move_mult;
    // leash: pulled too far from where the fight started -> walk home and forget everyone
    if m.position.h_dist(&m.anchor) > def.leash {
        m.target = None;
        m.pending_skill = None;
        set_state(ctx, m, MobState::Returning);
        action(ctx, m, "return", None, 0.0, 0.0, 0.0);
        return;
    }
    let target = top_threat(ctx, m.entity_id, targets)
        .or_else(|| m.target.and_then(|t| targets.iter().find(|x| x.id == t && x.alive)));
    let Some(t) = target.cloned() else {
        m.target = None;
        m.pending_skill = None;
        set_state(ctx, m, MobState::Returning);
        action(ctx, m, "return", None, 0.0, 0.0, 0.0);
        return;
    };
    m.target = Some(t.id);
    if def.flee_below > 0.0 && !def.is_boss && m.max_hp > 0.0 && m.hp / m.max_hp < def.flee_below
        && m.pending_skill.is_none() && since(ctx, m.state_since) > FLEE_SECS
    {
        set_state(ctx, m, MobState::Flee);
        action(ctx, m, "flee", Some(t.id), 0.0, 0.0, 0.0);
        return;
    }
    let dist = m.position.h_dist(&t.position);

    // a telegraphed attack lands now (if the target is still within reach)
    if let Some(sid) = m.pending_skill {
        m.rotation_y = m.position.h_yaw_to(&t.position);
        if !later(m.pending_at, ctx.timestamp) {
            m.pending_skill = None;
            let (dmg, aoe) = skill_numbers(ctx, def, sid);
            let dmg = dmg * (1.0 + dmg_bonus);
            let skill = skill_name(ctx, sid);
            if aoe > 0.0 {
                for x in targets.iter().filter(|x| x.alive && x.position.h_dist(&m.position) <= aoe) {
                    crate::host::damage_target(ctx, x.id, dmg, m.position, m.entity_id, &m.mob_type_id, &skill);
                }
            } else if dist <= def.attack_range + 0.75 {
                crate::host::damage_target(ctx, t.id, dmg, m.position, m.entity_id, &m.mob_type_id, &skill);
            }
        }
        return;
    }

    if dist <= def.attack_range {
        m.rotation_y = m.position.h_yaw_to(&t.position);
        let cd = def.attack_cooldown / (1.0 + speed_bonus);
        if since(ctx, m.last_attack) >= cd {
            m.last_attack = ctx.timestamp;
            let moves: Vec<MobSkillDefinition> = if silenced { Vec::new() } else {
                let mut v: Vec<_> = ctx.db.mob_skill_definition().by_type().filter(&m.mob_type_id).collect();
                v.sort_by_key(|s| s.order);
                v
            };
            let (sid, anim, dmg, aoe, windup) = if moves.is_empty() {
                (0, "attack".to_string(), def.attack_damage, 0.0, def.attack_windup)
            } else {
                let s = &moves[(m.attack_cycle as usize) % moves.len()];
                m.attack_cycle = m.attack_cycle.wrapping_add(1);
                (s.id, s.anim_name.clone(), s.damage, s.aoe_radius, s.windup)
            };
            m.pending_skill = Some(sid);
            m.pending_at = ctx.timestamp + secs(windup);
            action(ctx, m, &format!("attack:{anim}"), Some(t.id), dmg * (1.0 + dmg_bonus), aoe, windup);
        }
        return;
    }
    // attack slots: when the target already has MAX_ATTACKERS mobs on it, wait a little further out
    let slots_full = engaged.iter().filter(|(id, mid)| *id == t.id && *mid != m.entity_id).count() >= MAX_ATTACKERS;
    let stop_at = if slots_full { def.attack_range + 2.0 } else { def.attack_range * 0.85 };
    if dist > stop_at {
        let speed = def.chase_speed * if m.enrage_phase > 0 { 1.25 } else { 1.0 };
        let goal = m.position.h_step(&t.position, (dist - stop_at).min(speed * dt));
        walk(m, &goal, speed * dt, obstacles, positions);
    }
    m.rotation_y = m.position.h_yaw_to(&t.position);
}

/// skill_id of a move; id 0 = "attack" (the type's plain attack).
fn skill_name(ctx: &ReducerContext, sid: u64) -> String {
    if sid == 0 {
        return "attack".into();
    }
    ctx.db.mob_skill_definition().id().find(sid).map(|s| s.skill_id).unwrap_or_else(|| "attack".into())
}

/// The host's statuses on a mob (host::mob_status).
pub struct HostMobStatus {
    /// stunned / staggered / knocked down / knocked back: does nothing this tick, loses its wind-up
    pub locked: bool,
    /// walk speed x (0 = rooted)
    pub move_mult: f32,
    /// plain attacks only
    pub silenced: bool,
}

pub fn mob_alive(ctx: &ReducerContext, id: u64) -> bool {
    ctx.db.mob_entity().entity_id().find(id).map(|e| e.hp > 0.0).unwrap_or(false)
}

/// Walking home (Returning): immune to damage and to new host statuses.
pub fn mob_evading(ctx: &ReducerContext, id: u64) -> bool {
    ctx.db.mob_entity().entity_id().find(id).map(|e| e.state == MobState::Returning).unwrap_or(false)
}

pub fn mob_position(ctx: &ReducerContext, id: u64) -> Option<Vec3> {
    ctx.db.mob_entity().entity_id().find(id).filter(|e| e.hp > 0.0).map(|e| e.position)
}

/// Host-forced move (knockback / pull), obstacles respected.
pub fn set_mob_position(ctx: &ReducerContext, id: u64, to: Vec3) {
    let Some(mut m) = load(ctx, id) else { return };
    if !to.h_finite() || m.state == MobState::Death {
        return;
    }
    let obstacles: Vec<ObstacleBox> = ctx.db.obstacle_box().by_zone().filter(&m.zone).collect();
    let before = m.clone();
    m.position = avoid_obstacles(to, &obstacles);
    save(ctx, &m, Some(&before));
}

/// Host interrupt (stagger / stun): the telegraphed attack is lost.
pub fn interrupt(ctx: &ReducerContext, id: u64) {
    let Some(mut m) = load(ctx, id) else { return };
    if m.pending_skill.is_some() {
        let before = m.clone();
        m.pending_skill = None;
        save(ctx, &m, Some(&before));
    }
}

/// (damage, aoe radius) of a move; id 0 = the type's plain attack.
fn skill_numbers(ctx: &ReducerContext, def: &MobDefinition, sid: u64) -> (f32, f32) {
    if sid == 0 {
        return (def.attack_damage, 0.0);
    }
    ctx.db.mob_skill_definition().id().find(sid).map(|s| (s.damage, s.aoe_radius)).unwrap_or((def.attack_damage, 0.0))
}

/// One movement step toward `goal`: obstacles pushed out, other mobs kept `SEPARATION` apart, facing the motion.
fn walk(m: &mut Mob, goal: &Vec3, max_step: f32, obstacles: &[ObstacleBox], positions: &[(u64, Vec3)]) {
    if max_step <= 0.0 {
        return;                                   // rooted (host status): not even pushed by its neighbours
    }
    let mut next = m.position.h_step(goal, max_step);
    for (id, p) in positions {
        if *id == m.entity_id {
            continue;
        }
        let d = next.h_dist(p);
        if d < SEPARATION && d > 1e-3 {
            let push = (SEPARATION - d) * 0.5;
            next.x += (next.x - p.x) / d * push;
            next.z += (next.z - p.z) / d * push;
        }
    }
    next = avoid_obstacles(next, obstacles);
    if next.h_dist(&m.position) > 1e-3 {
        m.rotation_y = m.position.h_yaw_to(&next);
    }
    m.position = next;
}
