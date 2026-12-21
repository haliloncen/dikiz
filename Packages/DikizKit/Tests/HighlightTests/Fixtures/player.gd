class_name Player
extends CharacterBody2D

signal died(reason: String)

@export var speed: float = 220.0
@onready var sprite: Sprite2D = $Sprite2D

const JUMP := -400.0

func _physics_process(delta: float) -> void:
	# Horizontal movement.
	var dir := Input.get_axis("ui_left", "ui_right")
	velocity.x = dir * speed
	if is_on_floor() and Input.is_action_just_pressed("ui_accept"):
		velocity.y = JUMP
	move_and_slide()
