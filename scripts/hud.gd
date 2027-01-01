extends CanvasLayer
# Ch31 - HUD avec Radar et prompt d'interaction

const RadarScript = preload("res://scripts/radar.gd")

## Obsolète : le compteur suit maintenant GameSettings.show_perf (interrupteur du menu pause, touche F3)
@export var show_fps_on_start: bool = true

var _fps_label: Label
var _message: Label
var _hint: Label
var _prompt_label: Label
var _radar: Radar
var _carte: CarteZinder = null
var _message_tween: Tween
var _fps_timer: float = 0.0

func _ready() -> void:
        layer = 5
        var mobile: bool = OS.has_feature("mobile")
        var left: float = 56.0 if mobile else 14.0
        
        # --- RADAR ---
        _radar = RadarScript.new()
        _radar.custom_minimum_size = Vector2(160, 160)
        _radar.size = Vector2(160, 160)
        _radar.position = Vector2(left, 10.0)
        add_child(_radar)
        # appui sur le radar → carte complète de Zinder
        _radar.mouse_filter = Control.MOUSE_FILTER_STOP
        _radar.gui_input.connect(_on_radar_input)

        # --- ÉTIQUETTE « CARTE » SOUS LE RADAR ---
        var map_hint := _make_label(14)
        map_hint.text = "CARTE"
        map_hint.position = Vector2(left, 172.0)
        map_hint.custom_minimum_size = Vector2(160.0, 18.0)
        map_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        add_child(map_hint)
        
        # --- FPS ---
        _fps_label = _make_label(18)
        _pill(_fps_label)
        _fps_label.position = Vector2(left + 170.0, 10.0)
        GameSettings.load_settings()
        _fps_label.visible = GameSettings.show_perf
        add_child(_fps_label)
        
        # --- MESSAGES ---
        _message = _make_label(40)
        _message.set_anchors_preset(Control.PRESET_CENTER)
        _message.grow_horizontal = Control.GROW_DIRECTION_BOTH
        _message.grow_vertical = Control.GROW_DIRECTION_BOTH
        _message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        _message.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
        _pill(_message, 18)
        _message.modulate.a = 0.0
        add_child(_message)
        
        # --- PROMPT (Entrer dans véhicule) ---
        _prompt_label = _make_label(26)
        _prompt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
        _prompt_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
        _prompt_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
        _prompt_label.offset_bottom = -120.0
        _pill(_prompt_label, 16)
        _prompt_label.visible = false
        add_child(_prompt_label)
        
        if not mobile:
                _hint = _make_label(15)
                _hint.text = "ZQSD : bouger   Souris : caméra   E : Entrer/Sortir voiture   Espace : sauter   Maj : courir\nEn voiture : ZQSD conduire   Clic/F : klaxon   Espace : frein à main   V : 1re/3e personne   F3 : FPS   Échap : pause\nTouchez le radar (en haut à gauche) : carte de Zinder"
                _hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
                _hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
                _hint.offset_left = 14.0
                _hint.offset_bottom = -12.0
                add_child(_hint)
                var fade: Tween = create_tween()
                fade.tween_interval(12.0)
                fade.tween_property(_hint, "modulate:a", 0.0, 1.5)
        else:
                show_message("Touchez le radar pour ouvrir la carte de Zinder", 3.5, 22)

## Appui/tap sur le radar → ouvre la carte
func _on_radar_input(event: InputEvent) -> void:
        var tapped := false
        if event is InputEventScreenTouch and event.pressed:
                tapped = true
        elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
                tapped = true
        if tapped:
                _open_carte()

## Crée la carte au premier appel puis l'affiche (met le jeu en pause)
func _open_carte() -> void:
        if _carte == null:
                _carte = CarteZinder.new()
                _carte.teleport_requested.connect(_on_teleport_requested)
                add_child(_carte)
        _carte.set_player_world(_player_map_pos())
        _carte.open()

## Origine du jeu (rond-point ELF) dans le repère de la carte : m, x est, y sud
const MAP_ORIGIN := Vector2(-278.26, -181.95)

## Téléportation depuis la carte : coordonnées carte → coordonnées jeu,
## arrivée dans la rue la plus proche, regard tourné vers le lieu visé.
func _on_teleport_requested(destination: Vector2, target: Vector2, place_name: String) -> void:
        var player: Node = get_parent()
        if player == null or not player.has_method("teleport_to"):
                return
        var dest_game: Vector2 = destination - MAP_ORIGIN
        var target_game: Vector2 = target - MAP_ORIGIN
        var face: Vector2 = target_game - dest_game
        player.teleport_to(Vector3(dest_game.x, 0.6, dest_game.y), face)
        show_message("Téléportation : " + place_name, 2.5, 30)

func _player_map_pos() -> Vector2:
        var p: Node = get_parent()
        if p is Node3D:
                var g: Vector3 = (p as Node3D).global_position
                return Vector2(g.x, g.z) + MAP_ORIGIN
        return MAP_ORIGIN

## Fond « pilule » verre dépoli derrière un libellé du HUD.
func _pill(label: Label, radius: int = 12) -> void:
        var sb := StyleBoxFlat.new()
        sb.bg_color = Color(0.05, 0.08, 0.12, 0.72)
        sb.border_color = Color(1.0, 0.72, 0.20, 0.45)
        sb.set_border_width_all(1)
        sb.set_corner_radius_all(radius)
        sb.content_margin_left = 16.0
        sb.content_margin_right = 16.0
        sb.content_margin_top = 8.0
        sb.content_margin_bottom = 8.0
        sb.shadow_color = Color(0, 0, 0, 0.45)
        sb.shadow_size = 10
        label.add_theme_stylebox_override("normal", sb)

func _make_label(font_size: int) -> Label:
        var label: Label = Label.new()
        label.add_theme_font_size_override("font_size", font_size)
        label.add_theme_color_override("font_color", Color.WHITE)
        label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
        label.add_theme_constant_override("outline_size", 5)
        label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        return label

func _process(delta: float) -> void:
        if _radar != null and get_parent() != null:
                var player = get_parent()
                if "yaw" in player:
                        _radar.set_player_yaw(player.yaw)
        _fps_label.visible = GameSettings.show_perf   # suit l'interrupteur du menu pause (et F3)
        if not _fps_label.visible:
                return
        _fps_timer -= delta
        if _fps_timer > 0.0:
                return
        _fps_timer = 0.25
        var fps: float = Engine.get_frames_per_second()
        var frame_ms: float = 1000.0 / maxf(fps, 1.0)
        var info: String = "FPS %d  (%.1f ms)" % [int(fps), frame_ms]
        var calls: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
        if calls > 0:
                var prims: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
                info += "  ·  %d draw calls  ·  %d k tri" % [calls, int(float(prims) / 1000.0)]
        _fps_label.text = info

func toggle_fps() -> void:
        GameSettings.show_perf = not GameSettings.show_perf
        GameSettings.save_settings()
        _fps_label.visible = GameSettings.show_perf

func set_first_person(value: bool, announce: bool = true) -> void:
        if announce:
                show_message("Vue 1re personne" if value else "Vue 3e personne", 1.0, 24)

func show_message(text: String, duration: float = 1.5, font_size: int = 40) -> void:
        _message.text = text
        _message.add_theme_font_size_override("font_size", font_size)
        if _message_tween != null and _message_tween.is_valid():
                _message_tween.kill()
        _message.modulate.a = 1.0
        _message_tween = create_tween()
        _message_tween.tween_interval(maxf(duration - 0.4, 0.1))
        _message_tween.tween_property(_message, "modulate:a", 0.0, 0.4)

func show_prompt(text: String) -> void:
        _prompt_label.text = text
        _prompt_label.visible = true

func hide_prompt() -> void:
        _prompt_label.visible = false
