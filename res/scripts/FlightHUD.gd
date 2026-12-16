extends CanvasLayer
## FlightHUD.gd - Quản lý bảng đồng hồ bay (HudCanvas) + hiệu ứng G / dưới nước.

const HudCanvas := preload("res://res/scripts/HudCanvas.gd")

@export var plane_path: NodePath = ^"../PlayerPlane"
@export var terrain_path: NodePath = ^"../Island"

var canvas: Control
var show_hud: bool = true:
	set(v):
		show_hud = v
		if canvas != null:
			canvas.visible = v
var hud_minimal: bool = true:
	set(v):
		hud_minimal = v
		if canvas != null:
			canvas.hud_minimal = v
var show_minimap: bool = true:
	set(v):
		show_minimap = v
		if canvas != null:
			canvas.show_minimap = v
var units: int = 0:
	set(v):
		units = v
		if canvas != null:
			canvas.units = v

var _plane: Node
var _blackout: ColorRect


func _ready() -> void:
	_plane = get_node_or_null(plane_path)
	_blackout = get_node_or_null("BlackoutRect") as ColorRect
	for n in ["InfoLabel", "WarnLabel"]:
		var old := get_node_or_null(n)
		if old != null:
			old.queue_free()
	canvas = HudCanvas.new()
	canvas.name = "HudCanvas"
	canvas.plane = _plane as RigidBody3D
	canvas.terrain = get_node_or_null(terrain_path)
	canvas.hud_minimal = hud_minimal
	canvas.show_minimap = show_minimap
	canvas.units = units
	canvas.visible = show_hud
	add_child(canvas)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_H:
		show_hud = not show_hud


func _process(_delta: float) -> void:
	if _plane == null or _blackout == null:
		return
	var g_alpha: float = clampf((absf(_plane.g_force) - 5.2) / 4.0, 0.0, 0.78)
	if _plane.wrecked and _plane.wreck_reason == "water":
		var w: float = clampf(_plane.wreck_time / 1.5, 0.0, 1.0)
		_blackout.color = Color(0.0, 0.10, 0.18, 0.55 * w)
	else:
		_blackout.color = Color(0.0, 0.0, 0.0, g_alpha)
