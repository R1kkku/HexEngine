class_name HexEnragePhase
extends Resource

## Configurable Enrage / Phase Transition for Mobs and Bosses in HexEngine.
## Allows designers to define multiple enrage phases at specific HP percentages
## (e.g. Phase 1 at 75%, Phase 2 at 50%, Phase 3 at 20%).

@export var phase_index: int = 1
@export var phase_name: String = "Phase 2: Blazing Fury"

## HP percentage at which this enrage phase activates (e.g. 50 = triggers at 50% HP)
@export_range(1, 99) var hp_percent_trigger: int = 50

## Animation played during the enrage transition (e.g. 'enrage', 'roar', 'power_up')
@export var transition_anim: String = "enrage"

## Percentage increase in attack speed (e.g. 30 = attacks 30% faster)
@export_range(0, 200) var attack_speed_bonus_percent: int = 30

## Percentage increase in damage dealt (e.g. 25 = deals 25% more damage)
@export_range(0, 200) var damage_bonus_percent: int = 25

## Server notification broadcast to all players
@export var broadcast_message: String = "Warning: The Boss has entered Enrage Phase!"

func to_dict() -> Dictionary:
	return {
		"phase_index": phase_index,
		"phase_name": phase_name,
		"hp_fraction": hp_percent_trigger / 100.0,
		"transition_anim": transition_anim,
		"attack_speed_bonus": attack_speed_bonus_percent / 100.0,
		"damage_bonus": damage_bonus_percent / 100.0,
		"broadcast_message": broadcast_message
	}

