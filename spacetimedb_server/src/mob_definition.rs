use spacetimedb::SpacetimeType;
use serde::{Deserialize, Serialize};

#[derive(SpacetimeType, Clone, Debug, Serialize, Deserialize)]
pub struct MobDefinitionData {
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
}

impl MobDefinitionData {
    pub fn goblin_warrior() -> Self {
        Self {
            mob_type_id: "goblin_warrior".to_string(),
            name: "Goblin Warrior".to_string(),
            max_hp: 80,
            patrol_speed: 2.8,
            chase_speed: 4.8,
            aggro_radius: 12.0,
            attack_range: 2.0,
            attack_damage: 12,
            attack_cooldown_ms: 2000,
            respawn_time_ms: 25000,
        }
    }

    pub fn forest_wolf() -> Self {
        Self {
            mob_type_id: "forest_wolf".to_string(),
            name: "Forest Wolf".to_string(),
            max_hp: 60,
            patrol_speed: 3.5,
            chase_speed: 6.2,
            aggro_radius: 15.0,
            attack_range: 2.2,
            attack_damage: 18,
            attack_cooldown_ms: 1600,
            respawn_time_ms: 20000,
        }
    }

    pub fn orc_berserker() -> Self {
        Self {
            mob_type_id: "orc_berserker".to_string(),
            name: "Orc Berserker".to_string(),
            max_hp: 240,
            patrol_speed: 2.2,
            chase_speed: 4.2,
            aggro_radius: 14.0,
            attack_range: 2.5,
            attack_damage: 35,
            attack_cooldown_ms: 2800,
            respawn_time_ms: 45000,
        }
    }
}

