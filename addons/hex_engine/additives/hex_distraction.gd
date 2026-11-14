class_name HexDistraction
extends Node3D

## Spatial Distraction Event Generator for HexEngine in Godot 4.
## Replicates HexAIDistraction.cs from HexEngine v3.4.22.
## Generates noise/visual distractions that pull nearby agents into DISTRACTED state.

@export var distract_on_ready: bool = false
@export var distraction_radius: float = 12.0
@export var distract_only_prioritized: bool = false
@export var sound_noise_level: float = 50.0

func _ready() -> void:
	if distract_on_ready:
		trigger_distraction()


## Triggers a spatial distraction at this node's global position.
func trigger_distraction() -> void:
	var tree = get_tree()
	if not tree:
		return
	
	var hex_agents = tree.get_nodes_in_group("HexEnemy")
	var candidates: Array[Node] = []
	
	for agent in hex_agents:
		if not is_instance_valid(agent) or not agent.has_method("distract"):
			continue
		var dist = global_position.distance_to(agent.global_position)
		if dist <= distraction_radius:
			candidates.append(agent)
	
	if candidates.is_empty():
		return
	
	if distract_only_prioritized:
		# Pick closest or highest priority agent
		var best_agent: Node = null
		var min_dist: float = 999999.0
		for a in candidates:
			var d = global_position.distance_to(a.global_position)
			if d < min_dist:
				min_dist = d
				best_agent = a
		if best_agent:
			best_agent.distract(global_position)
	else:
		# Distract all agents in radius
		for a in candidates:
			a.distract(global_position)

