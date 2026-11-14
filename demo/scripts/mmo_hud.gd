class_name MMOHud
extends CanvasLayer

## In-game MMORPG HUD displaying Player Status, Target Mob Frame,
## and Server Combat & Loot Notifications.

@export var player: MMORPGPlayer = null
@export var bridge: SpacetimeDBBridge = null

# UI Elements
@onready var player_hp_bar: ProgressBar = $PlayerPanel/HPBar
@onready var player_gold_label: Label = $PlayerPanel/GoldLabel
@onready var player_xp_label: Label = $PlayerPanel/XPLabel

@onready var target_panel: Panel = $TargetPanel
@onready var target_name_label: Label = $TargetPanel/TargetName
@onready var target_hp_bar: ProgressBar = $TargetPanel/TargetHPBar

@onready var notification_container: VBoxContainer = $NotificationContainer

var player_hp: int = 100
var player_max_hp: int = 100
var player_gold: int = 0
var player_xp: int = 0

func _ready() -> void:
	if not target_panel:
		_build_ui_nodes()
	
	target_panel.visible = false
	
	if bridge:
		bridge.loot_received.connect(_on_loot_received)


func _process(_delta: float) -> void:
	if not player:
		return
	
	# Update target frame if a mob is targeted
	if is_instance_valid(player.selected_target):
		target_panel.visible = true
		var target = player.selected_target
		
		var mob_name = target.name
		var cur_hp = 100
		var max_hp = 100
		
		if target is HexClientMob:
			mob_name = target.mob_type_id.capitalize()
			cur_hp = target.current_hp
			max_hp = target.max_hp
		elif target.has_node("HexHealth"):
			var health = target.get_node("HexHealth")
			cur_hp = int(health.current_health)
			max_hp = int(health.max_health)
			
		target_name_label.text = mob_name
		target_hp_bar.max_value = max_hp
		target_hp_bar.value = cur_hp
	else:
		target_panel.visible = false


func _on_loot_received(item_name: String, gold: int, xp: int) -> void:
	player_gold += gold
	player_xp += xp
	player_gold_label.text = "Gold: %d" % player_gold
	player_xp_label.text = "XP: %d" % player_xp
	
	show_notification("Loot: %s | +%d Gold | +%d XP" % [item_name, gold, xp], Color(1.0, 0.85, 0.2))


func show_notification(text_msg: String, color: Color = Color.WHITE) -> void:
	var label = Label.new()
	label.text = text_msg
	label.modulate = color
	label.add_theme_font_size_override("font_size", 18)
	notification_container.add_child(label)
	
	# Fade and slide out
	var tween = create_tween()
	tween.tween_interval(2.5)
	tween.tween_property(label, "modulate:a", 0.0, 0.8)
	tween.tween_callback(label.queue_free)


func _build_ui_nodes() -> void:
	# Build Player Status Panel (Top Left)
	var p_panel = Panel.new()
	p_panel.name = "PlayerPanel"
	p_panel.custom_minimum_size = Vector2(220, 80)
	p_panel.position = Vector2(20, 20)
	add_child(p_panel)
	
	var p_label = Label.new()
	p_label.text = "Player Status"
	p_label.position = Vector2(10, 5)
	p_panel.add_child(p_label)
	
	player_hp_bar = ProgressBar.new()
	player_hp_bar.name = "HPBar"
	player_hp_bar.max_value = 100
	player_hp_bar.value = 100
	player_hp_bar.custom_minimum_size = Vector2(200, 20)
	player_hp_bar.position = Vector2(10, 30)
	p_panel.add_child(player_hp_bar)
	
	player_gold_label = Label.new()
	player_gold_label.name = "GoldLabel"
	player_gold_label.text = "Gold: 0"
	player_gold_label.position = Vector2(10, 55)
	p_panel.add_child(player_gold_label)
	
	player_xp_label = Label.new()
	player_xp_label.name = "XPLabel"
	player_xp_label.text = "XP: 0"
	player_xp_label.position = Vector2(110, 55)
	p_panel.add_child(player_xp_label)
	
	# Build Target Panel (Top Center)
	target_panel = Panel.new()
	target_panel.name = "TargetPanel"
	target_panel.custom_minimum_size = Vector2(260, 60)
	target_panel.position = Vector2(450, 20)
	add_child(target_panel)
	
	target_name_label = Label.new()
	target_name_label.name = "TargetName"
	target_name_label.text = "Monster Name"
	target_name_label.position = Vector2(10, 5)
	target_panel.add_child(target_name_label)
	
	target_hp_bar = ProgressBar.new()
	target_hp_bar.name = "TargetHPBar"
	target_hp_bar.max_value = 100
	target_hp_bar.value = 100
	target_hp_bar.custom_minimum_size = Vector2(240, 20)
	target_hp_bar.position = Vector2(10, 30)
	target_panel.add_child(target_hp_bar)
	
	# Notification Container (Center-Right)
	notification_container = VBoxContainer.new()
	notification_container.name = "NotificationContainer"
	notification_container.position = Vector2(800, 100)
	add_child(notification_container)
