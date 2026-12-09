class_name HexBossSkill
extends Resource

## Configurable Combat Skill / Move for Mobs and Bosses in HexEngine.
## Allows designers to pick the exact animation, damage, AoE radius,
## cooldown, and telegraph visual color directly in the Godot Inspector.

@export var skill_id: String = "ground_slam"
@export var display_name: String = "Ground Slam"

## The exact animation name inside your model's AnimationPlayer
@export var anim_name: String = "ground_slam"

## Damage dealt to target (or all targets in AoE radius)
@export var damage: int = 75

## 0.0 = Single-target attack. > 0.0 = AoE circle around the mob/boss
@export var aoe_radius: float = 6.0

## Cooldown before this skill can be used again
@export var cooldown_seconds: float = 6.0

## Color of the ground telegraph warning circle
@export var telegraph_color: Color = Color(1.0, 0.25, 0.1, 0.7)

## Seconds between the telegraph (animation + ring) and the damage: the players' window to block or dodge.
@export_range(0.0, 5.0, 0.05) var windup_seconds: float = 0.8

func to_dict() -> Dictionary:
	return {
		"skill_id": skill_id,
		"display_name": display_name,
		"anim_name": anim_name,
		"damage": damage,
		"aoe_radius": aoe_radius,
		"windup": windup_seconds,
		"cooldown_ms": int(cooldown_seconds * 1000.0),
		"telegraph_color": {
			"r": telegraph_color.r,
			"g": telegraph_color.g,
			"b": telegraph_color.b,
			"a": telegraph_color.a
		}
	}

