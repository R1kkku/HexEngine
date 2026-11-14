use spacetimedb::SpacetimeType;
use serde::{Deserialize, Serialize};

#[derive(SpacetimeType, Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum MobServerState {
    Normal = 0,
    Alert = 1,
    Attack = 2,
    Distracted = 3,
    Hit = 4,
    Death = 5,
}

impl MobServerState {
    pub fn as_str(&self) -> &'static str {
        match self {
            MobServerState::Normal => "Normal",
            MobServerState::Alert => "Alert",
            MobServerState::Attack => "Attack",
            MobServerState::Distracted => "Distracted",
            MobServerState::Hit => "Hit",
            MobServerState::Death => "Death",
        }
    }
}

#[derive(SpacetimeType, Clone, Debug, Serialize, Deserialize)]
pub struct MobCombatAction {
    pub mob_entity_id: u64,
    pub action_type: String, // "attack", "hit", "death", "alert", "distracted"
    pub target_id: Option<u64>,
    pub damage: u32,
    pub timestamp_ms: u64,
}

