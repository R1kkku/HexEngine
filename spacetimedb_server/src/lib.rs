use spacetimedb::{table, reducer, ReducerContext, Identity, Table, Timestamp, ScheduleAt};
use serde::{Deserialize, Serialize};

mod spatial;
mod mob_definition;
mod mob_ai;

use spatial::Vec3;
use mob_definition::MobDefinitionData;
use mob_ai::MobServerState;

// ============================================================================
// DATABASE TABLES
// ============================================================================

#[table(name = mob_definition, public)]
pub struct MobDefinition {
    #[primary_key]
    pub mob_type_id: String,
    pub name: String,
    pub max_hp: u32,
    pub patrol_speed: f32,
    pub chase_speed: f32,
    pub aggro_radius: f32,
    pub attack_range: f32,
    pub attack_damage: u32,
    pub attack_cooldown_ms: u64,
    pub respawn_time_ms: u64,
    pub xp_reward: u32,
    pub is_boss: bool,
}

#[table(name = mob_skill_definition, public)]
pub struct MobSkillDefinition {
    #[primary_key]
    #[auto_inc]
    pub id: u64,
    pub mob_type_id: String,
    pub skill_id: String,
    pub display_name: String,
    pub anim_name: String,
    pub damage: u32,
    pub aoe_radius: f32,
    pub cooldown_ms: u64,
}

#[table(name = mob_enrage_definition, public)]
pub struct MobEnrageDefinition {
    #[primary_key]
    #[auto_inc]
    pub id: u64,
    pub mob_type_id: String,
    pub phase_index: u32,
    pub phase_name: String,
    pub hp_percent_trigger: u32,
    pub transition_anim: String,
    pub attack_speed_bonus_percent: u32,
    pub damage_bonus_percent: u32,
    pub broadcast_message: String,
}

#[table(name = mob_spawn, public)]
pub struct MobSpawn {
    #[primary_key]
    #[auto_inc]
    pub spawn_id: u64,
    pub mob_type_id: String,
    pub custom_max_hp: u32,
    pub spawn_count: u32,
    pub respawn_seconds: f32,
    pub spawn_radius: f32,
    pub origin: Vec3,
    pub loop_patrol: bool,
    pub waypoints: Vec<Vec3>,
}

#[table(name = mob_entity, public)]
pub struct MobEntity {
    #[primary_key]
    #[auto_inc]
    pub entity_id: u64,
    pub spawn_id: u64,
    pub mob_type_id: String,
    pub position: Vec3,
    pub rotation_y: f32,
    pub state: MobServerState,
    pub current_hp: u32,
    pub max_hp: u32,
    pub target_player_id: Option<u64>,
    pub current_waypoint_idx: u32,
    pub last_attack_timestamp_ms: u64,
    pub death_timestamp_ms: u64,
    pub distraction_point: Option<Vec3>,
    pub distraction_end_ms: u64,
    pub current_enrage_phase: u32, // Track which enrage phase the boss is currently in!
    pub attack_cycle_index: u32,
}

#[table(name = mob_threat, public)]
pub struct MobThreat {
    #[primary_key]
    #[auto_inc]
    pub id: u64,
    pub mob_entity_id: u64,
    pub player_id: u64,
    pub threat_points: u32,
}

#[table(name = mob_loot_drop, public)]
pub struct MobLootDrop {
    #[primary_key]
    #[auto_inc]
    pub drop_id: u64,
    pub mob_entity_id: u64,
    pub killer_player_id: u64,
    pub item_name: String,
    pub gold_amount: u32,
    pub xp_awarded: u32,
    pub timestamp_ms: u64,
}

#[table(name = mob_action, public)]
pub struct MobAction {
    #[primary_key]
    #[auto_inc]
    pub action_id: u64,
    pub mob_entity_id: u64,
    pub action_type: String, // exact developer-chosen anim_name!
    pub target_id: Option<u64>,
    pub damage: u32,
    pub aoe_radius: f32,
    pub timestamp_ms: u64,
}

#[table(name = obstacle_box, public)]
pub struct ObstacleBox {
    #[primary_key]
    #[auto_inc]
    pub obstacle_id: u64,
    pub name: String,
    pub min_x: f32,
    pub max_x: f32,
    pub min_z: f32,
    pub max_z: f32,
    pub height: f32,
}

#[table(name = player, public)]
pub struct Player {
    #[primary_key]
    #[auto_inc]
    pub player_id: u64,
    pub identity: Identity,
    pub name: String,
    pub position: Vec3,
    pub rotation_y: f32,
    pub hp: u32,
    pub max_hp: u32,
    pub xp: u32,
    pub gold: u32,
    pub role: String,
}

#[table(name = mob_tick_schedule)]
pub struct MobTickSchedule {
    #[primary_key]
    pub id: u64,
    pub scheduled_id: u64,
}

// Serialization models matching Godot export
#[derive(Deserialize, Serialize)]
pub struct SkillImportItem {
    pub skill_id: String,
    pub display_name: String,
    pub anim_name: String,
    pub damage: u32,
    pub aoe_radius: f32,
    pub cooldown_ms: u64,
}

#[derive(Deserialize, Serialize)]
pub struct EnrageImportItem {
    pub phase_index: u32,
    pub phase_name: String,
    pub hp_percent_trigger: u32,
    pub transition_anim: String,
    pub attack_speed_bonus_percent: u32,
    pub damage_bonus_percent: u32,
    pub broadcast_message: String,
}

#[derive(Deserialize, Serialize)]
pub struct SpawnerImportItem {
    pub spawner_id: u64,
    pub mob_type_id: String,
    #[serde(default = "default_hp")]
    pub custom_max_hp: u32,
    #[serde(default = "default_dmg")]
    pub custom_attack_damage: u32,
    #[serde(default = "default_cd")]
    pub attack_cooldown_ms: u64,
    pub spawn_count: u32,
    pub respawn_seconds: f32,
    pub spawn_radius: f32,
    pub position: Vec3,
    pub loop_patrol: bool,
    pub waypoints: Vec<Vec3>,
    #[serde(default)]
    pub is_boss: bool,
    #[serde(default)]
    pub moveset: Vec<SkillImportItem>,
    #[serde(default)]
    pub enrage_phases: Vec<EnrageImportItem>,
}

fn default_hp() -> u32 { 100 }
fn default_dmg() -> u32 { 20 }
fn default_cd() -> u64 { 2000 }

#[derive(Deserialize, Serialize)]
pub struct SpawnerImportRoot {
    pub spawners: Vec<SpawnerImportItem>,
}

#[derive(Deserialize, Serialize)]
pub struct ObstacleImportItem {
    pub name: String,
    pub min_x: f32,
    pub max_x: f32,
    pub min_z: f32,
    pub max_z: f32,
    pub height: f32,
}

#[derive(Deserialize, Serialize)]
pub struct ObstacleImportRoot {
    pub obstacles: Vec<ObstacleImportItem>,
}

// ============================================================================
// REDUCERS
// ============================================================================

#[reducer(init)]
pub fn init(ctx: &ReducerContext) -> Result<(), String> {
    log::info!("Initializing HexEngine SpacetimeDB MMORPG Server Module...");

    let goblin = MobDefinitionData::goblin_warrior();
    ctx.db.mob_definition().insert(MobDefinition {
        mob_type_id: goblin.mob_type_id,
        name: goblin.name,
        max_hp: goblin.max_hp,
        patrol_speed: goblin.patrol_speed,
        chase_speed: goblin.chase_speed,
        aggro_radius: goblin.aggro_radius,
        attack_range: goblin.attack_range,
        attack_damage: goblin.attack_damage,
        attack_cooldown_ms: goblin.attack_cooldown_ms,
        respawn_time_ms: goblin.respawn_time_ms,
        xp_reward: 45,
        is_boss: false,
    });

    let wolf = MobDefinitionData::forest_wolf();
    ctx.db.mob_definition().insert(MobDefinition {
        mob_type_id: wolf.mob_type_id,
        name: wolf.name,
        max_hp: wolf.max_hp,
        patrol_speed: wolf.patrol_speed,
        chase_speed: wolf.chase_speed,
        aggro_radius: wolf.aggro_radius,
        attack_range: wolf.attack_range,
        attack_damage: wolf.attack_damage,
        attack_cooldown_ms: wolf.attack_cooldown_ms,
        respawn_time_ms: wolf.respawn_time_ms,
        xp_reward: 30,
        is_boss: false,
    });

    // Default World Boss Definition
    ctx.db.mob_definition().insert(MobDefinition {
        mob_type_id: "boss_dragon_warlord".to_string(),
        name: "Dragon Warlord Ignis".to_string(),
        max_hp: 5000,
        patrol_speed: 3.0,
        chase_speed: 5.5,
        aggro_radius: 25.0,
        attack_range: 4.0,
        attack_damage: 65,
        attack_cooldown_ms: 2200,
        respawn_time_ms: 120000,
        xp_reward: 1500,
        is_boss: true,
    });

    let next_tick = ctx.timestamp + std::time::Duration::from_millis(100);
    ctx.db.schedule_tick_mobs(ScheduleAt::Time(next_tick));

    log::info!("HexEngine server module initialized successfully.");
    Ok(())
}

/// Imports spawners, custom HP, movesets, and multiple enrage phases directly exported from Godot!
#[reducer]
pub fn init_spawns(ctx: &ReducerContext, spawns_json: String) -> Result<(), String> {
    let parsed: SpawnerImportRoot = serde_json::from_str(&spawns_json)
        .map_err(|e| format!("Failed to parse JSON from Godot exporter: {}", e))?;

    log::info!("Importing {} mob spawners from Godot...", parsed.spawners.len());

    for item in parsed.spawners {
        let def = ctx.db.mob_definition().mob_type_id().find(&item.mob_type_id);
        let max_hp = if item.custom_max_hp > 0 { item.custom_max_hp } else { def.map(|d| d.max_hp).unwrap_or(100) };

        // Save Custom Moveset defined by the developer in Godot!
        for skill in item.moveset {
            ctx.db.mob_skill_definition().insert(MobSkillDefinition {
                id: 0,
                mob_type_id: item.mob_type_id.clone(),
                skill_id: skill.skill_id,
                display_name: skill.display_name,
                anim_name: skill.anim_name,
                damage: skill.damage,
                aoe_radius: skill.aoe_radius,
                cooldown_ms: skill.cooldown_ms,
            });
        }

        // Save Multiple Enrage Phases defined by the developer in Godot!
        for enrage in item.enrage_phases {
            ctx.db.mob_enrage_definition().insert(MobEnrageDefinition {
                id: 0,
                mob_type_id: item.mob_type_id.clone(),
                phase_index: enrage.phase_index,
                phase_name: enrage.phase_name,
                hp_percent_trigger: enrage.hp_percent_trigger,
                transition_anim: enrage.transition_anim,
                attack_speed_bonus_percent: enrage.attack_speed_bonus_percent,
                damage_bonus_percent: enrage.damage_bonus_percent,
                broadcast_message: enrage.broadcast_message,
            });
        }

        let spawn_record = ctx.db.mob_spawn().insert(MobSpawn {
            spawn_id: 0,
            mob_type_id: item.mob_type_id.clone(),
            custom_max_hp: max_hp,
            spawn_count: item.spawn_count,
            respawn_seconds: item.respawn_seconds,
            spawn_radius: item.spawn_radius,
            origin: item.position,
            loop_patrol: item.loop_patrol,
            waypoints: item.waypoints.clone(),
        });

        for i in 0..item.spawn_count {
            let offset_x = (i as f32 * 1.5) - ((item.spawn_count as f32) * 0.75);
            let initial_pos = Vec3::new(item.position.x + offset_x, item.position.y, item.position.z);

            ctx.db.mob_entity().insert(MobEntity {
                entity_id: 0,
                spawn_id: spawn_record.spawn_id,
                mob_type_id: item.mob_type_id.clone(),
                position: initial_pos,
                rotation_y: 0.0,
                state: MobServerState::Normal,
                current_hp: max_hp,
                max_hp,
                target_player_id: None,
                current_waypoint_idx: 0,
                last_attack_timestamp_ms: 0,
                death_timestamp_ms: 0,
                distraction_point: None,
                distraction_end_ms: 0,
                current_enrage_phase: 0,
                attack_cycle_index: 0,
            });
        }
    }

    log::info!("Godot mob spawners successfully populated in SpacetimeDB!");
    Ok(())
}

/// Imports level obstacle bounding boxes from Godot.
#[reducer]
pub fn init_obstacles(ctx: &ReducerContext, obstacles_json: String) -> Result<(), String> {
    let parsed: ObstacleImportRoot = serde_json::from_str(&obstacles_json)
        .map_err(|e| format!("Failed to parse obstacles JSON: {}", e))?;

    for obs in parsed.obstacles {
        ctx.db.obstacle_box().insert(ObstacleBox {
            obstacle_id: 0,
            name: obs.name,
            min_x: obs.min_x,
            max_x: obs.max_x,
            min_z: obs.min_z,
            max_z: obs.max_z,
            height: obs.height,
        });
    }

    Ok(())
}

fn avoid_obstacles(next_pos: Vec3, obstacles: &[ObstacleBox]) -> Vec3 {
    let mut resolved = next_pos;
    for obs in obstacles {
        let margin = 0.6f32;
        if resolved.x >= (obs.min_x - margin) && resolved.x <= (obs.max_x + margin)
            && resolved.z >= (obs.min_z - margin) && resolved.z <= (obs.max_z + margin)
        {
            let dist_min_x = (resolved.x - obs.min_x).abs();
            let dist_max_x = (resolved.x - obs.max_x).abs();
            let dist_min_z = (resolved.z - obs.min_z).abs();
            let dist_max_z = (resolved.z - obs.max_z).abs();

            let min_dist = dist_min_x.min(dist_max_x).min(dist_min_z).min(dist_max_z);
            if min_dist == dist_min_x {
                resolved.x = obs.min_x - margin;
            } else if min_dist == dist_max_x {
                resolved.x = obs.max_x + margin;
            } else if min_dist == dist_min_z {
                resolved.z = obs.min_z - margin;
            } else {
                resolved.z = obs.max_z + margin;
            }
        }
    }
    resolved
}

fn get_top_threat_player_id(ctx: &ReducerContext, mob_id: u64) -> Option<u64> {
    let mut top_player: Option<u64> = None;
    let mut highest_points: u32 = 0;

    for threat in ctx.db.mob_threat().iter() {
        if threat.mob_entity_id == mob_id && threat.threat_points > highest_points {
            highest_points = threat.threat_points;
            top_player = Some(threat.player_id);
        }
    }
    top_player
}

/// The 100ms authoritative AI simulation tick for all active mobs & bosses.
#[reducer]
pub fn tick_mobs(ctx: &ReducerContext) -> Result<(), String> {
    let now_ms = ctx.timestamp.to_micros_since_epoch() / 1000;
    let dt = 0.1f32;
    let server_activation_radius = 75.0f32;

    let players: Vec<Player> = ctx.db.player().iter().collect();
    let obstacles: Vec<ObstacleBox> = ctx.db.obstacle_box().iter().collect();
    let mobs: Vec<MobEntity> = ctx.db.mob_entity().iter().collect();
    let all_skills: Vec<MobSkillDefinition> = ctx.db.mob_skill_definition().iter().collect();
    let all_enrages: Vec<MobEnrageDefinition> = ctx.db.mob_enrage_definition().iter().collect();

    for mut mob in mobs {
        let def = match ctx.db.mob_definition().mob_type_id().find(&mob.mob_type_id) {
            Some(d) => d,
            None => continue,
        };

        let spawn = match ctx.db.mob_spawn().spawn_id().find(mob.spawn_id) {
            Some(s) => s,
            None => continue,
        };

        // Server-side AI Hibernation: if normal state and no players nearby, sleep!
        if mob.state == MobServerState::Normal && !def.is_boss {
            let player_nearby = players.iter().any(|p| mob.position.distance_2d(&p.position) <= server_activation_radius);
            if !player_nearby {
                continue;
            }
        }

        // Multi-Enrage Evaluation: checks developer-configured enrage phases!
        let mob_enrage_phases: Vec<&MobEnrageDefinition> = all_enrages.iter()
            .filter(|e| e.mob_type_id == mob.mob_type_id)
            .collect();

        if mob.max_hp > 0 && mob.current_hp > 0 {
            let cur_hp_pct = (mob.current_hp * 100) / mob.max_hp;
            for phase in &mob_enrage_phases {
                if cur_hp_pct <= phase.hp_percent_trigger && mob.current_enrage_phase < phase.phase_index {
                    mob.current_enrage_phase = phase.phase_index;

                    // Trigger the developer's exact transition animation!
                    ctx.db.mob_action().insert(MobAction {
                        action_id: 0,
                        mob_entity_id: mob.entity_id,
                        action_type: phase.transition_anim.clone(),
                        target_id: mob.target_player_id,
                        damage: 0,
                        aoe_radius: 12.0,
                        timestamp_ms: now_ms,
                    });
                    break;
                }
            }
        }

        // Active Enrage buffs calculation
        let active_enrage = mob_enrage_phases.iter().find(|e| e.phase_index == mob.current_enrage_phase);
        let speed_boost = active_enrage.map(|e| e.attack_speed_bonus_percent).unwrap_or(0);
        let dmg_boost = active_enrage.map(|e| e.damage_bonus_percent).unwrap_or(0);

        match mob.state {
            MobServerState::Death => {
                let respawn_ms = (spawn.respawn_seconds * 1000.0) as u64;
                if mob.death_timestamp_ms > 0 && now_ms >= (mob.death_timestamp_ms + respawn_ms) {
                    mob.current_hp = mob.max_hp;
                    mob.state = MobServerState::Normal;
                    mob.position = spawn.origin;
                    mob.target_player_id = None;
                    mob.death_timestamp_ms = 0;
                    mob.current_enrage_phase = 0;
                    mob.attack_cycle_index = 0;

                    let old_threats: Vec<u64> = ctx.db.mob_threat().iter()
                        .filter(|t| t.mob_entity_id == mob.entity_id)
                        .map(|t| t.id)
                        .collect();
                    for t_id in old_threats {
                        ctx.db.mob_threat().id().delete(t_id);
                    }

                    ctx.db.mob_entity().entity_id().update(mob);
                }
            }

            MobServerState::Hit => {
                let flinch_time = if def.is_boss { 100 } else { 400 };
                if now_ms >= (mob.last_attack_timestamp_ms + flinch_time) {
                    mob.state = MobServerState::Attack;
                    ctx.db.mob_entity().entity_id().update(mob);
                }
            }

            MobServerState::Distracted => {
                if now_ms >= mob.distraction_end_ms {
                    mob.state = MobServerState::Alert;
                    mob.distraction_point = None;
                    ctx.db.mob_entity().entity_id().update(mob);
                } else if let Some(dist_pt) = mob.distraction_point {
                    if mob.position.distance_2d(&dist_pt) > 1.0 {
                        let next = mob.position.move_toward(&dist_pt, def.patrol_speed * dt);
                        mob.position = avoid_obstacles(next, &obstacles);
                        mob.rotation_y = mob.position.yaw_to(&dist_pt);
                        ctx.db.mob_entity().entity_id().update(mob);
                    }
                }
            }

            MobServerState::Attack => {
                let active_target_id = get_top_threat_player_id(ctx, mob.entity_id)
                    .or(mob.target_player_id);

                let target_player = active_target_id
                    .and_then(|id| players.iter().find(|p| p.player_id == id));

                if let Some(target) = target_player {
                    mob.target_player_id = Some(target.player_id);
                    let dist = mob.position.distance_2d(&target.position);

                    let leash = if def.is_boss { def.aggro_radius * 3.0 } else { def.aggro_radius * 2.0 };
                    if dist > leash {
                        mob.target_player_id = None;
                        mob.state = MobServerState::Alert;
                        ctx.db.mob_entity().entity_id().update(mob);
                    } else if dist <= def.attack_range {
                        mob.rotation_y = mob.position.yaw_to(&target.position);

                        // Cooldown with developer enrage speed bonus!
                        let base_cd = def.attack_cooldown_ms;
                        let effective_cd = if speed_boost > 0 {
                            (base_cd * 100) / (100 + speed_boost as u64)
                        } else {
                            base_cd
                        };

                        if now_ms >= (mob.last_attack_timestamp_ms + effective_cd) {
                            mob.last_attack_timestamp_ms = now_ms;

                            // Fetch the developer's custom moveset for this mob type!
                            let custom_moves: Vec<&MobSkillDefinition> = all_skills.iter()
                                .filter(|s| s.mob_type_id == mob.mob_type_id)
                                .collect();

                            let (action_name, base_dmg, aoe_radius) = if !custom_moves.is_empty() {
                                let idx = (mob.attack_cycle_index as usize) % custom_moves.len();
                                mob.attack_cycle_index = (mob.attack_cycle_index + 1) % (custom_moves.len() as u32);
                                let skill = custom_moves[idx];
                                (skill.anim_name.clone(), skill.damage, skill.aoe_radius)
                            } else {
                                ("attack".to_string(), def.attack_damage, 0.0)
                            };

                            // Apply developer's enrage damage boost!
                            let final_dmg = if dmg_boost > 0 {
                                base_dmg + ((base_dmg * dmg_boost) / 100)
                            } else {
                                base_dmg
                            };

                            // Emit the action with developer's exact animation name!
                            ctx.db.mob_action().insert(MobAction {
                                action_id: 0,
                                mob_entity_id: mob.entity_id,
                                action_type: action_name.clone(),
                                target_id: Some(target.player_id),
                                damage: final_dmg,
                                aoe_radius,
                                timestamp_ms: now_ms,
                            });

                            if aoe_radius > 0.0 {
                                for mut p in players.clone() {
                                    if mob.position.distance_2d(&p.position) <= aoe_radius {
                                        p.hp = p.hp.saturating_sub(final_dmg);
                                        ctx.db.player().player_id().update(p);
                                    }
                                }
                            } else {
                                let mut p = target.clone();
                                p.hp = p.hp.saturating_sub(final_dmg);
                                ctx.db.player().player_id().update(p);
                            }
                        }

                        ctx.db.mob_entity().entity_id().update(mob);
                    } else {
                        let speed = if mob.current_enrage_phase > 0 { def.chase_speed * 1.25 } else { def.chase_speed };
                        let next = mob.position.move_toward(&target.position, speed * dt);
                        mob.position = avoid_obstacles(next, &obstacles);
                        mob.rotation_y = mob.position.yaw_to(&target.position);
                        ctx.db.mob_entity().entity_id().update(mob);
                    }
                } else {
                    mob.target_player_id = None;
                    mob.state = MobServerState::Alert;
                    ctx.db.mob_entity().entity_id().update(mob);
                }
            }

            MobServerState::Normal | MobServerState::Alert => {
                let mut closest_player: Option<&Player> = None;
                let mut min_dist = def.aggro_radius;

                for p in &players {
                    let d = mob.position.distance_2d(&p.position);
                    if d < min_dist {
                        min_dist = d;
                        closest_player = Some(p);
                    }
                }

                if let Some(target) = closest_player {
                    mob.target_player_id = Some(target.player_id);
                    mob.state = MobServerState::Attack;
                    mob.rotation_y = mob.position.yaw_to(&target.position);

                    ctx.db.mob_threat().insert(MobThreat {
                        id: 0,
                        mob_entity_id: mob.entity_id,
                        player_id: target.player_id,
                        threat_points: 10,
                    });

                    ctx.db.mob_action().insert(MobAction {
                        action_id: 0,
                        mob_entity_id: mob.entity_id,
                        action_type: "alert".to_string(),
                        target_id: Some(target.player_id),
                        damage: 0,
                        aoe_radius: 0.0,
                        timestamp_ms: now_ms,
                    });

                    ctx.db.mob_entity().entity_id().update(mob);
                } else {
                    if !spawn.waypoints.is_empty() {
                        let idx = (mob.current_waypoint_idx as usize) % spawn.waypoints.len();
                        let target_wp = spawn.waypoints[idx];

                        if mob.position.distance_2d(&target_wp) <= 1.0 {
                            let next_idx = if spawn.loop_patrol {
                                ((idx + 1) % spawn.waypoints.len()) as u32
                            } else {
                                (idx + 1).min(spawn.waypoints.len() - 1) as u32
                            };
                            mob.current_waypoint_idx = next_idx;
                        } else {
                            let next = mob.position.move_toward(&target_wp, def.patrol_speed * dt);
                            mob.position = avoid_obstacles(next, &obstacles);
                            mob.rotation_y = mob.position.yaw_to(&target_wp);
                        }
                        ctx.db.mob_entity().entity_id().update(mob);
                    }
                }
            }
        }
    }

    let next_tick = ctx.timestamp + std::time::Duration::from_millis(100);
    ctx.db.schedule_tick_mobs(ScheduleAt::Time(next_tick));

    Ok(())
}

/// Called by ANY client when attacking a mob or boss!
#[reducer]
pub fn player_attack_mob(
    ctx: &ReducerContext,
    mob_entity_id: u64,
    damage: u32,
    threat_points_generated: u32,
    _skill_id: String,
) -> Result<(), String> {
    let now_ms = ctx.timestamp.to_micros_since_epoch() / 1000;

    let mut mob = ctx.db.mob_entity().entity_id().find(mob_entity_id)
        .ok_or_else(|| format!("Mob entity {} not found", mob_entity_id))?;

    if mob.state == MobServerState::Death {
        return Ok(());
    }

    let def = ctx.db.mob_definition().mob_type_id().find(&mob.mob_type_id);
    let caller_player = ctx.db.player().iter().find(|p| p.identity == ctx.sender);
    let caller_id = caller_player.as_ref().map(|p| p.player_id).unwrap_or(0);

    if caller_id > 0 {
        let threat_to_add = if threat_points_generated > 0 { threat_points_generated } else { damage };
        let existing_threat = ctx.db.mob_threat().iter()
            .find(|t| t.mob_entity_id == mob_entity_id && t.player_id == caller_id);

        if let Some(mut t) = existing_threat {
            t.threat_points += threat_to_add;
            ctx.db.mob_threat().id().update(t);
        } else {
            ctx.db.mob_threat().insert(MobThreat {
                id: 0,
                mob_entity_id,
                player_id: caller_id,
                threat_points: threat_to_add,
            });
        }
    }

    mob.current_hp = mob.current_hp.saturating_sub(damage);

    if mob.current_hp == 0 {
        mob.state = MobServerState::Death;
        mob.death_timestamp_ms = now_ms;
        mob.target_player_id = None;

        let xp = def.as_ref().map(|d| d.xp_reward).unwrap_or(50);
        let gold = if def.as_ref().map(|d| d.is_boss).unwrap_or(false) { 500 } else { 15 };

        if let Some(mut p) = caller_player {
            p.xp += xp;
            p.gold += gold;
            ctx.db.player().player_id().update(p);
        }

        ctx.db.mob_loot_drop().insert(MobLootDrop {
            drop_id: 0,
            mob_entity_id,
            killer_player_id: caller_id,
            item_name: format!("{} Epic Trophy", mob.mob_type_id),
            gold_amount: gold,
            xp_awarded: xp,
            timestamp_ms: now_ms,
        });

        ctx.db.mob_action().insert(MobAction {
            action_id: 0,
            mob_entity_id,
            action_type: "death".to_string(),
            target_id: Some(caller_id),
            damage,
            aoe_radius: 0.0,
            timestamp_ms: now_ms,
        });
    } else {
        mob.state = MobServerState::Hit;
        mob.last_attack_timestamp_ms = now_ms;

        ctx.db.mob_action().insert(MobAction {
            action_id: 0,
            mob_entity_id,
            action_type: "hit".to_string(),
            target_id: Some(caller_id),
            damage,
            aoe_radius: 0.0,
            timestamp_ms: now_ms,
        });
    }

    ctx.db.mob_entity().entity_id().update(mob);
    Ok(())
}

/// Tank Taunt Ability: Immediately sets the player's threat to 1.5x of top threat!
#[reducer]
pub fn player_taunt_mob(ctx: &ReducerContext, mob_entity_id: u64) -> Result<(), String> {
    let caller_player = ctx.db.player().iter().find(|p| p.identity == ctx.sender)
        .ok_or_else(|| "Player not found".to_string())?;

    let highest_current_threat = ctx.db.mob_threat().iter()
        .filter(|t| t.mob_entity_id == mob_entity_id)
        .map(|t| t.threat_points)
        .max()
        .unwrap_or(100);

    let new_threat = (highest_current_threat * 15) / 10 + 50;

    let existing = ctx.db.mob_threat().iter()
        .find(|t| t.mob_entity_id == mob_entity_id && t.player_id == caller_player.player_id);

    if let Some(mut t) = existing {
        t.threat_points = new_threat;
        ctx.db.mob_threat().id().update(t);
    } else {
        ctx.db.mob_threat().insert(MobThreat {
            id: 0,
            mob_entity_id,
            player_id: caller_player.player_id,
            threat_points: new_threat,
        });
    }

    if let Some(mut mob) = ctx.db.mob_entity().entity_id().find(mob_entity_id) {
        mob.target_player_id = Some(caller_player.player_id);
        mob.state = MobServerState::Attack;
        ctx.db.mob_entity().entity_id().update(mob);
    }

    Ok(())
}

/// Called when player throws a rock or makes a sound distraction.
#[reducer]
pub fn player_distract(ctx: &ReducerContext, x: f32, y: f32, z: f32, radius: f32) -> Result<(), String> {
    let now_ms = ctx.timestamp.to_micros_since_epoch() / 1000;
    let dist_point = Vec3::new(x, y, z);

    let mobs: Vec<MobEntity> = ctx.db.mob_entity().iter().collect();
    for mut mob in mobs {
        let def = ctx.db.mob_definition().mob_type_id().find(&mob.mob_type_id);
        if def.map(|d| d.is_boss).unwrap_or(false) {
            continue; // Bosses are immune to rock distractions!
        }

        if mob.state == MobServerState::Death || mob.state == MobServerState::Attack {
            continue;
        }

        if mob.position.distance_2d(&dist_point) <= radius {
            mob.state = MobServerState::Distracted;
            mob.distraction_point = Some(dist_point);
            mob.distraction_end_ms = now_ms + 4000;

            ctx.db.mob_action().insert(MobAction {
                action_id: 0,
                mob_entity_id: mob.entity_id,
                action_type: "distracted".to_string(),
                target_id: None,
                damage: 0,
                aoe_radius: 0.0,
                timestamp_ms: now_ms,
            });

            ctx.db.mob_entity().entity_id().update(mob);
        }
    }

    Ok(())
}

/// Player updates their position for sensory FOV & proximity checks.
#[reducer]
pub fn update_player_transform(ctx: &ReducerContext, position: Vec3, rotation_y: f32) -> Result<(), String> {
    if let Some(mut p) = ctx.db.player().iter().find(|p| p.identity == ctx.sender) {
        p.position = position;
        p.rotation_y = rotation_y;
        ctx.db.player().player_id().update(p);
    } else {
        ctx.db.player().insert(Player {
            player_id: 0,
            identity: ctx.sender,
            name: "Adventurer".to_string(),
            position,
            rotation_y,
            hp: 100,
            max_hp: 100,
            xp: 0,
            gold: 0,
            role: "DPS".to_string(),
        });
    }
    Ok(())
}
