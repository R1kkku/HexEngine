class_name HitStateBehaviour
extends HexBehaviour

## Hit State Behaviour: Damage Flinch & Reaction Cooldowns.
## Replicates HitStateBehaviour.cs from HexEngine v3.4.22.

@export_group("Animations")
@export var hit_anims: Array[String] = ["hit"]
@export var hit_anim_blend: float = 0.1
@export var hit_duration: float = 0.5

@export_group("Cooldowns")
@export var use_hit_cooldown: bool = true
@export var max_consecutive_hits: int = 3
@export var hit_cooldown_duration: float = 3.0

var hit_timer: float = 0.0
var consecutive_hits: int = 0
var cooldown_timer: float = 0.0

func open() -> void:
	hit_timer = hit_duration
	consecutive_hits += 1
	
	if hex_ai:
		hex_ai.stop_moving()
		var anim = hit_anims[randi() % hit_anims.size()] if not hit_anims.is_empty() else "hit"
		hex_ai.play_animation(anim, hit_anim_blend)


func main(delta: float) -> void:
	if not hex_ai:
		return
	
	hit_timer -= delta
	if hit_timer <= 0.0:
		# Return to combat or alert
		if is_instance_valid(hex_ai.enemy_to_attack):
			hex_ai.change_state(HexAI.State.ATTACK)
		else:
			hex_ai.change_state(HexAI.State.ALERT)


func can_react_to_hit() -> bool:
	if not use_hit_cooldown:
		return true
	if consecutive_hits >= max_consecutive_hits:
		return false
	return true


func update_cooldown(delta: float) -> void:
	if consecutive_hits >= max_consecutive_hits:
		cooldown_timer += delta
		if cooldown_timer >= hit_cooldown_duration:
			consecutive_hits = 0
			cooldown_timer = 0.0


func close() -> void:
	pass

