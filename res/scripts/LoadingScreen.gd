extends Control

@export_file("*.tscn") var target_scene_path: String = "res://res/scenes/world/MainWorld.tscn"
@export var slide_interval: float = 4.5
@export var fade_duration: float = 1.1
@export var min_display_time: float = 3.0

const SLIDE_PATHS: Array[String] = [
	"res://res/assets/ui/loading_1.png",
	"res://res/assets/ui/loading_2.png",
	"res://res/assets/ui/loading_3.png",
	"res://res/assets/ui/loading_4.png",
]

const TIPS: Array[String] = [
	"Tip: Keep gentle pitch inputs when banking over Echo Isle.",
	"Tip: Watch the lighthouse beam when flying through dusk storms.",
	"Tip: Skimming low over the turquoise lagoon feels great — watch your altitude.",
	"Tip: Open the Pause Menu to switch weather, time of day, or graphics quality.",
]

@onready var _bg_a: TextureRect = $BackgroundA
@onready var _bg_b: TextureRect = $BackgroundB
@onready var _progress_bar: ProgressBar = $BottomOverlay/Margin/VBox/ProgressBar
@onready var _status_label: Label = $BottomOverlay/Margin/VBox/HeaderRow/StatusLabel
@onready var _tip_label: Label = $BottomOverlay/Margin/VBox/HeaderRow/TipLabel

var _textures: Array[Texture2D] = []
var _slide_index: int = 0
var _slide_timer: float = 0.0
var _elapsed: float = 0.0
var _showing_a: bool = true
var _load_started: bool = false
var _load_progress: Array = []
var _tip_index: int = 0
var _transitioning: bool = false
var _fade_tween: Tween = null
var _kb_tween: Tween = null


func _ready() -> void:
	for path in SLIDE_PATHS:
		if ResourceLoader.exists(path):
			var tex := load(path) as Texture2D
			if tex != null:
				_textures.append(tex)

	if _textures.is_empty():
		_status_label.text = "LOADING... 0%"
	else:
		_textures.shuffle()
		_bg_a.texture = _textures[0]
		_bg_a.modulate.a = 1.0
		_bg_b.modulate.a = 0.0
		_animate_ken_burns(_bg_a)

	_tip_label.text = TIPS[0]
	_progress_bar.value = 0.0

	if not ResourceLoader.exists(target_scene_path):
		push_error("LoadingScreen: target scene not found: " + target_scene_path)
		_status_label.text = "SCENE NOT FOUND"
		return

	var err := ResourceLoader.load_threaded_request(target_scene_path)
	if err == OK:
		_load_started = true
	else:
		push_error("LoadingScreen: failed to start threaded load (err=%d)" % err)


func _process(delta: float) -> void:
	_elapsed += delta
	_slide_timer += delta

	if _textures.size() > 1 and _slide_timer >= slide_interval:
		_slide_timer = 0.0
		_crossfade_next_slide()

	if not _load_started or _transitioning:
		return

	var status := ResourceLoader.load_threaded_get_status(target_scene_path, _load_progress)
	var raw_progress := 0.0
	if _load_progress.size() > 0:
		raw_progress = clampf(float(_load_progress[0]) * 100.0, 0.0, 100.0)

	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		_progress_bar.value = lerpf(_progress_bar.value, raw_progress, clampf(delta * 6.0, 0.0, 1.0))
		_status_label.text = "LOADING... %d%%" % int(_progress_bar.value)
	elif status == ResourceLoader.THREAD_LOAD_LOADED:
		_progress_bar.value = lerpf(_progress_bar.value, 100.0, clampf(delta * 8.0, 0.0, 1.0))
		_status_label.text = "LOADING... %d%%" % int(round(_progress_bar.value))
		if _elapsed >= min_display_time and _progress_bar.value >= 99.0:
			_transitioning = true
			if _fade_tween != null and _fade_tween.is_valid():
				_fade_tween.kill()
			if _kb_tween != null and _kb_tween.is_valid():
				_kb_tween.kill()
			var packed := ResourceLoader.load_threaded_get(target_scene_path) as PackedScene
			if packed != null:
				get_tree().change_scene_to_packed(packed)
			else:
				_status_label.text = "LOAD FAILED"
	else:
		_status_label.text = "LOAD ERROR"


func _crossfade_next_slide() -> void:
	_slide_index = (_slide_index + 1) % _textures.size()
	_tip_index = (_tip_index + 1) % TIPS.size()
	_tip_label.text = TIPS[_tip_index]

	var outgoing := _bg_a if _showing_a else _bg_b
	var incoming := _bg_b if _showing_a else _bg_a
	_showing_a = not _showing_a

	incoming.texture = _textures[_slide_index]
	incoming.scale = Vector2(1.0, 1.0)
	incoming.modulate.a = 0.0

	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween().set_parallel(true)
	_fade_tween.tween_property(incoming, "modulate:a", 1.0, fade_duration)
	_fade_tween.tween_property(outgoing, "modulate:a", 0.0, fade_duration)
	_animate_ken_burns(incoming)


func _animate_ken_burns(target: TextureRect) -> void:
	if _kb_tween != null and _kb_tween.is_valid():
		_kb_tween.kill()
	target.pivot_offset = get_viewport_rect().size * 0.5
	target.scale = Vector2(1.0, 1.0)
	_kb_tween = create_tween()
	_kb_tween.tween_property(target, "scale", Vector2(1.05, 1.05), slide_interval + fade_duration).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
