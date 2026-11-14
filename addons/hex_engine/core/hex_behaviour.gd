class_name HexBehaviour
extends Node

## Abstract Base Class for all HexEngine State Behaviours.
## Mirrors HexBehaviour from HexEngine Engine.

var hex_ai: Node = null
var hex: Node: get = _get_hex_ai, set = _set_hex_ai
func _get_hex_ai(): return hex_ai
func _set_hex_ai(val): hex_ai = val

## Called when the state is entered.
func open() -> void:
	pass

## Called every physics frame while this state is active.
func main(delta: float) -> void:
	pass

## Called when exiting this state.
func close() -> void:
	pass

