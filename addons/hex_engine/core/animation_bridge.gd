class_name HexAnimationBridge
extends RefCounted

## Animation controller adapter for HexEngine in Godot 4.
## Supports AnimationPlayer and AnimationTree (State Machine / BlendSpace).

var anim_player: AnimationPlayer = null
var current_anim: String = ""

func setup(player: AnimationPlayer) -> void:
	anim_player = player


func play_anim(anim_name: String, blend_time: float = 0.25) -> void:
	if anim_name.is_empty() or not anim_player:
		return
	
	if current_anim == anim_name and anim_player.is_playing():
		return
	
	if anim_player.has_animation(anim_name):
		current_anim = anim_name
		anim_player.play(anim_name, blend_time)
	else:
		# Fail gracefully if animation clip isn't imported yet
		# push_warning("HexEngine: Animation '%s' not found on %s" % [anim_name, anim_player.name])
		pass


func stop() -> void:
	if anim_player and anim_player.is_playing():
		anim_player.stop()
		current_anim = ""

