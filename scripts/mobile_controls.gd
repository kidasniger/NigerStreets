extends Control
class_name MobileControls
# Commandes tactiles refondues : boutons verre dépoli, libellés français,
# état enfoncé visible, vibration légère, zones tactiles élargies.

var move_vector: Vector2 = Vector2.ZERO
var run_held: bool = false
var vehicle_mode: bool = false:
        set(value):
                if value == vehicle_mode: return
                vehicle_mode = value
                _reset_all_inputs()
# --- Mode conduite : sorties lues par le joueur ---
var drive_steer: float = 0.0      # -1 gauche, +1 droite
var drive_throttle: float = 0.0   # +1 accélère, -1 marche arrière
var drive_brake: bool = false
var drive_horn: bool = false
## Boutons temporaires pour régler la position assise (à mettre à false quand c'est réglé)
var show_seat_tuning: bool = false
var debug_text: String = ""
var _seat_adjust: Vector3 = Vector3.ZERO
var _door_toggle_requested: bool = false
var _drive_fingers: Dictionary = {}
var _btn_centers: Dictionary = {}
var _btn_radii: Dictionary = {}
var _tune_buttons: Array[Dictionary] = []
var _jump_requested: bool = false
var _camera_toggle_requested: bool = false
var enter_exit_requested: bool = false
var _look_delta: Vector2 = Vector2.ZERO
var _last_touch: Dictionary = {}   # index du doigt -> dernière position
var _move_finger: int = -1
var _look_finger: int = -1
var _run_finger: int = -1
var _pressed: Dictionary = {}   # nom du bouton -> index du doigt (état enfoncé)

var _joy_radius: float = 92.0
var _joy_home: Vector2 = Vector2.ZERO
var _joy_center: Vector2 = Vector2.ZERO
var _jump_center: Vector2 = Vector2.ZERO
var _gas_center: Vector2 = Vector2.ZERO
var _run_center: Vector2 = Vector2.ZERO
var _cam_center: Vector2 = Vector2.ZERO
var _horn_center: Vector2 = Vector2.ZERO
var _enter_center: Vector2 = Vector2.ZERO
var _jump_r: float = 58.0
var _gas_r: float = 70.0
var _run_r: float = 46.0
var _cam_r: float = 36.0
var _horn_r: float = 50.0
var _enter_r: float = 40.0
var _scale: float = 1.0
var _move_zone_x: float = 500.0

func _ready() -> void:
        mouse_filter = Control.MOUSE_FILTER_IGNORE
        resized.connect(_update_layout)
        _update_layout()
        queue_redraw()

func _update_layout() -> void:
        var w: float = size.x
        var h: float = size.y
        if w <= 0.0 or h <= 0.0:
                return
        _scale = clampf(h / 720.0, 0.6, 1.6)
        var s: float = _scale
        var inset_left: float = 0.0
        var inset_right: float = 0.0
        var inset_bottom: float = 0.0
        if OS.has_feature("mobile"):
                var window_size: Vector2i = DisplayServer.window_get_size()
                if window_size.x > 0 and window_size.y > 0:
                        var safe: Rect2i = DisplayServer.get_display_safe_area()
                        var factor: float = h / float(window_size.y)
                        inset_left = clampf(float(safe.position.x) * factor, 0.0, 160.0)
                        inset_right = clampf(float(window_size.x - safe.end.x) * factor, 0.0, 160.0)
                        inset_bottom = clampf(float(window_size.y - safe.end.y) * factor, 0.0, 120.0)
        var margin: float = 36.0 * s
        var right_edge: float = w - inset_right - margin
        var bottom_edge: float = h - inset_bottom - margin
        _joy_radius = 96.0 * s
        _gas_r = 74.0 * s
        _jump_r = 62.0 * s
        _run_r = 50.0 * s
        _cam_r = 40.0 * s
        _horn_r = 52.0 * s
        _enter_r = 46.0 * s
        _joy_home = Vector2(inset_left + margin + _joy_radius, bottom_edge - _joy_radius)
        _joy_center = _joy_home
        _gas_center = Vector2(right_edge - _gas_r, bottom_edge - _gas_r)
        _jump_center = Vector2(_gas_center.x, _gas_center.y - _gas_r - _jump_r - 14.0 * s)
        _horn_center = Vector2(_jump_center.x - _jump_r - _horn_r - 22.0 * s, _jump_center.y)
        _run_center = Vector2(_gas_center.x - _gas_r - _run_r - 22.0 * s, bottom_edge - _run_r)
        _enter_center = Vector2(_run_center.x - _run_r - _enter_r - 22.0 * s, _run_center.y)
        _cam_center = Vector2(w - inset_right - 24.0 * s - _cam_r, 24.0 * s + _cam_r)
        _move_zone_x = w * 0.42
        # --- Boutons du mode conduite ---
        var steer_r: float = 66.0 * s
        var left_c := Vector2(inset_left + margin + steer_r, bottom_edge - steer_r)
        _btn_centers = {
                "left": left_c,
                "right": Vector2(left_c.x + steer_r * 2.0 + 26.0 * s, left_c.y),
                "gas": _gas_center,
                "rev": _jump_center,
                "brake": _run_center,
                "horn": _horn_center,
        }
        _btn_radii = {
                "left": steer_r, "right": steer_r, "gas": 74.0 * s,
                "rev": 50.0 * s, "brake": 52.0 * s, "horn": 44.0 * s,
        }
        _tune_buttons.clear()
        var tr: float = 21.0 * s
        var tx: float = _cam_center.x - _cam_r - 14.0 * s - tr
        var labels: Array[String] = ["Z-", "Z+", "Y-", "Y+", "X-", "X+", "DOOR"]
        var deltas: Array[Vector3] = [Vector3(0.0, 0.0, -0.05), Vector3(0.0, 0.0, 0.05), Vector3(0.0, -0.05, 0.0), Vector3(0.0, 0.05, 0.0), Vector3(-0.05, 0.0, 0.0), Vector3(0.05, 0.0, 0.0), Vector3.ZERO]
        for i in range(7):
                _tune_buttons.append({"label": labels[i], "door": i == 6, "delta": deltas[i], "center": Vector2(tx - float(i) * (tr * 2.0 + 6.0 * s), _cam_center.y), "r": tr})
        queue_redraw()

const GOLD: Color = Color(1.0, 0.72, 0.20)

## Bouton tactile « verre dépoli » : ombre, fond translucide, anneau, libellé.
func _draw_button(center: Vector2, r: float, fill: Color, label: String, font_size: int, pressed: bool = false) -> void:
        var s: float = _scale
        var rr: float = r * (0.94 if pressed else 1.0)
        draw_circle(center + Vector2(0.0, 3.0 * s), rr, Color(0.0, 0.0, 0.0, 0.35))
        var col: Color = fill
        col.a = 0.82 if pressed else 0.52
        draw_circle(center, rr, col)
        draw_arc(center, rr - 2.0 * s, 0.0, TAU, 48, GOLD if pressed else Color(1.0, 1.0, 1.0, 0.38), 3.0 * s, true)
        draw_arc(center, rr - 7.0 * s, PI * 1.15, PI * 1.85, 24, Color(1.0, 1.0, 1.0, 0.20), 3.0 * s, true)
        _draw_text_centered(center, label, font_size)

func _draw() -> void:
        if vehicle_mode:
                _draw_vehicle_controls()
                return
        var s: float = _scale
        var moving: bool = _move_finger != -1
        var ring_center: Vector2 = _joy_center if moving else _joy_home
        var knob: Vector2 = ring_center + move_vector * _joy_radius
        var idle_alpha: float = 1.0 if moving else 0.62
        # Joystick : base verre, flèches de direction, pommeau doré
        draw_circle(ring_center + Vector2(0.0, 3.0 * s), _joy_radius, Color(0.0, 0.0, 0.0, 0.30 * idle_alpha))
        draw_circle(ring_center, _joy_radius, Color(0.07, 0.09, 0.13, 0.42 * idle_alpha))
        draw_arc(ring_center, _joy_radius - 3.0 * s, 0.0, TAU, 56, Color(1.0, 1.0, 1.0, 0.30 * idle_alpha), 3.5 * s, true)
        for dir: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
                var tip: Vector2 = ring_center + dir * (_joy_radius - 14.0 * s)
                var side: Vector2 = Vector2(-dir.y, dir.x) * 8.0 * s
                draw_colored_polygon(PackedVector2Array([tip, tip - dir * 13.0 * s + side, tip - dir * 13.0 * s - side]), Color(1.0, 1.0, 1.0, 0.35 * idle_alpha))
        draw_circle(knob + Vector2(0.0, 2.0 * s), 44.0 * s, Color(0.0, 0.0, 0.0, 0.35))
        draw_circle(knob, 44.0 * s, Color(0.10, 0.13, 0.19, 0.78 * idle_alpha))
        draw_arc(knob, 41.0 * s, 0.0, TAU, 44, Color(GOLD.r, GOLD.g, GOLD.b, 0.75 * idle_alpha), 3.5 * s, true)
        draw_circle(knob, 15.0 * s, Color(GOLD.r, GOLD.g, GOLD.b, 0.85 * idle_alpha))
        _draw_button(_run_center, _run_r, Color(0.10, 0.22, 0.34), "COURIR", int(17.0 * s), run_held)
        _draw_button(_jump_center, _jump_r, Color(0.16, 0.20, 0.34), "SAUTER", int(19.0 * s), _pressed.has("jump"))
        _draw_button(_cam_center, _cam_r, Color(0.10, 0.13, 0.18), "CAM", int(16.0 * s), _pressed.has("cam"))
        _draw_button(_enter_center, _enter_r, Color(0.10, 0.34, 0.16), "VOITURE", int(15.0 * s), _pressed.has("enter"))

func _draw_vehicle_controls() -> void:
        var s: float = _scale
        var info: Dictionary = {
                "gas": ["GAZ", 24, Color(0.08, 0.34, 0.14)],
                "rev": ["RECUL", 16, Color(0.30, 0.22, 0.08)],
                "brake": ["FREIN", 17, Color(0.42, 0.10, 0.08)],
                "horn": ["KLAXON", 15, Color(0.10, 0.24, 0.34)],
        }
        var down: Array = _drive_fingers.values()
        # Direction : grandes flèches dessinées
        for key: String in ["left", "right"]:
                var c: Vector2 = _btn_centers[key]
                var r: float = _btn_radii[key]
                var pressed: bool = down.has(key)
                _draw_button(c, r, Color(0.10, 0.18, 0.30), "", int(20.0 * s), pressed)
                var dir: float = -1.0 if key == "left" else 1.0
                var tip: Vector2 = c + Vector2(dir * 26.0 * s, 0.0)
                draw_colored_polygon(PackedVector2Array([
                        tip,
                        c + Vector2(-dir * 16.0 * s, -24.0 * s),
                        c + Vector2(-dir * 16.0 * s, 24.0 * s),
                ]), Color(1.0, 1.0, 1.0, 0.95 if pressed else 0.80))
        for key: String in info.keys():
                var c2: Vector2 = _btn_centers[key]
                var r2: float = _btn_radii[key]
                _draw_button(c2, r2, info[key][2], info[key][0], int(float(info[key][1]) * s), down.has(key))
        _draw_button(_cam_center, _cam_r, Color(0.10, 0.13, 0.18), "CAM", int(16.0 * s), _pressed.has("cam"))
        _draw_button(_enter_center, _enter_r, Color(0.10, 0.34, 0.16), "SORTIR", int(15.0 * s), _pressed.has("enter"))
        if show_seat_tuning:
                for b: Dictionary in _tune_buttons:
                        draw_circle(b["center"], b["r"], Color(0.35, 0.30, 0.05, 0.60))
                        _draw_text_centered(b["center"], b["label"], int((11.0 if b["door"] else 15.0) * s))
                if not debug_text.is_empty():
                        var font: Font = ThemeDB.fallback_font
                        draw_string(font, Vector2(_cam_center.x - 420.0 * s, _cam_center.y + 56.0 * s), debug_text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(18.0 * s), Color(1.0, 0.95, 0.5, 0.95))

func _draw_text_centered(center: Vector2, value: String, font_size: int) -> void:
        var font: Font = ThemeDB.fallback_font
        var width: float = font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
        var position_text: Vector2 = center + Vector2(-width * 0.5, float(font_size) * 0.35)
        draw_string(font, position_text, value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(1.0, 1.0, 1.0, 0.92))

func _input(event: InputEvent) -> void:
        if not visible:
                return
        if event is InputEventScreenTouch:
                var touch: InputEventScreenTouch = event as InputEventScreenTouch
                if touch.pressed:
                        _last_touch[touch.index] = touch.position
                        _handle_touch_down(touch.position, touch.index)
                else:
                        _last_touch.erase(touch.index)
                        _handle_touch_up(touch.index)
        elif event is InputEventScreenDrag:
                _handle_touch_drag(event as InputEventScreenDrag)

func _handle_touch_down(position_touch: Vector2, finger: int) -> void:
        queue_redraw()   # tout appui peut changer l'affichage (joystick, bouton enfoncé)
        var tolerance: float = 12.0 * _scale
        if vehicle_mode:
                _handle_vehicle_touch_down(position_touch, finger, tolerance)
                return
        if position_touch.distance_to(_jump_center) <= _jump_r + tolerance:
                _jump_requested = true
                _press("jump", finger)
                return
        if position_touch.distance_to(_cam_center) <= _cam_r + tolerance:
                _camera_toggle_requested = true
                _press("cam", finger)
                return
        if position_touch.distance_to(_run_center) <= _run_r + tolerance:
                run_held = true
                _run_finger = finger
                return
        if position_touch.distance_to(_enter_center) <= _enter_r + tolerance:
                enter_exit_requested = true
                _press("enter", finger)
                return
        if position_touch.x < _move_zone_x and position_touch.y > size.y * 0.2 and _move_finger == -1:
                _move_finger = finger
                var pad: float = _joy_radius + 8.0 * _scale
                _joy_center = Vector2(
                        clampf(position_touch.x, pad, maxf(_move_zone_x, pad)),
                        clampf(position_touch.y, pad, maxf(size.y - pad, pad))
                )
                _update_move(position_touch)
                return
        if position_touch.x >= _move_zone_x and _look_finger == -1:
                _look_finger = finger

func _handle_vehicle_touch_down(position_touch: Vector2, finger: int, tolerance: float) -> void:
        if position_touch.distance_to(_enter_center) <= _enter_r + tolerance:
                enter_exit_requested = true
                _press("enter", finger)
                return
        if position_touch.distance_to(_cam_center) <= _cam_r + tolerance:
                _camera_toggle_requested = true
                _press("cam", finger)
                return
        if show_seat_tuning:
                for b: Dictionary in _tune_buttons:
                        if position_touch.distance_to(b["center"]) <= float(b["r"]) + tolerance:
                                if b["door"]: _door_toggle_requested = true
                                else: _seat_adjust += b["delta"]
                                return
        var btn: String = _drive_button_at(position_touch, tolerance)
        if not btn.is_empty():
                _drive_fingers[finger] = btn
                _recompute_drive_state()
                _vibrate()
                return
        if _look_finger == -1:
                _look_finger = finger

func _drive_button_at(position_touch: Vector2, tolerance: float) -> String:
        for key: String in _btn_centers.keys():
                var c: Vector2 = _btn_centers[key]
                if position_touch.distance_to(c) <= float(_btn_radii[key]) + tolerance:
                        return key
        return ""

func _recompute_drive_state() -> void:
        var steer: float = 0.0
        var throttle: float = 0.0
        var brake: bool = false
        var horn: bool = false
        for btn: String in _drive_fingers.values():
                match btn:
                        "left": steer -= 1.0
                        "right": steer += 1.0
                        "gas": throttle += 1.0
                        "rev": throttle -= 1.0
                        "brake": brake = true
                        "horn": horn = true
        drive_steer = clampf(steer, -1.0, 1.0)
        drive_throttle = clampf(throttle, -1.0, 1.0)
        drive_brake = brake
        drive_horn = horn

func _press(name: String, finger: int) -> void:
        _pressed[name] = finger
        _vibrate()
        queue_redraw()

func _vibrate() -> void:
        if GameSettings.is_mobile():
                Input.vibrate_handheld(12)

func _reset_all_inputs() -> void:
        _pressed.clear()
        queue_redraw()
        _drive_fingers.clear()
        drive_steer = 0.0; drive_throttle = 0.0; drive_brake = false; drive_horn = false
        _move_finger = -1; _look_finger = -1; _run_finger = -1
        move_vector = Vector2.ZERO; run_held = false
        _joy_center = _joy_home

func _update_move(position_touch: Vector2) -> void:
        var offset: Vector2 = position_touch - _joy_center
        if offset.length() > _joy_radius:
                _joy_center += offset.normalized() * (offset.length() - _joy_radius)
                offset = position_touch - _joy_center
        move_vector = offset.limit_length(_joy_radius) / _joy_radius

func _handle_touch_drag(event: InputEventScreenDrag) -> void:
        queue_redraw()
        if vehicle_mode and _drive_fingers.has(event.index):
                # Glisser d'un bouton à l'autre (ex. de gauche à droite)
                var btn: String = _drive_button_at(event.position, 6.0 * _scale)
                if btn.is_empty(): _drive_fingers.erase(event.index)
                else: _drive_fingers[event.index] = btn
                _recompute_drive_state()
                return
        if event.index == _move_finger:
                _update_move(event.position)
        elif event.index == _look_finger:
                _look_delta += _drag_delta(event)

## Sur le Web, Godot calcule mal le déplacement quand deux doigts sont posés
## (il mélange les positions des doigts) : on le calcule nous-mêmes, doigt par doigt.
func _drag_delta(event: InputEventScreenDrag) -> Vector2:
        if not OS.has_feature("web"):
                return event.screen_relative
        var last: Vector2 = _last_touch.get(event.index, event.position)
        _last_touch[event.index] = event.position
        return (event.position - last) * get_viewport().get_final_transform().get_scale()

func _handle_touch_up(finger: int) -> void:
        for name: String in _pressed.keys():
                if int(_pressed[name]) == finger:
                        _pressed.erase(name)
        queue_redraw()
        if _drive_fingers.has(finger):
                _drive_fingers.erase(finger)
                _recompute_drive_state()
        if finger == _move_finger:
                _move_finger = -1
                move_vector = Vector2.ZERO
                _joy_center = _joy_home
        if finger == _look_finger:
                _look_finger = -1
        if finger == _run_finger:
                _run_finger = -1
                run_held = false

func consume_jump() -> bool:
        var value: bool = _jump_requested
        _jump_requested = false
        return value
func consume_camera_toggle() -> bool:
        var value: bool = _camera_toggle_requested
        _camera_toggle_requested = false
        return value
func consume_enter_exit() -> bool:
        var value: bool = enter_exit_requested
        enter_exit_requested = false
        return value
func is_looking() -> bool:
        return _look_finger != -1
func consume_door_toggle() -> bool:
        var value: bool = _door_toggle_requested
        _door_toggle_requested = false
        return value
func consume_seat_adjust() -> Vector3:
        var value: Vector3 = _seat_adjust
        _seat_adjust = Vector3.ZERO
        return value
func consume_look_delta() -> Vector2:
        var value: Vector2 = _look_delta
        _look_delta = Vector2.ZERO
        return value
