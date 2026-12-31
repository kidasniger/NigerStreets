extends Control
class_name Radar
# Mini-radar carre facon GTA V : vraie carte de Zinder (routes + cours d'eau) centree sur le
# joueur et tournant avec lui. Donnees : zinder_map.json, chargees en tache de fond puis
# indexees en grille de 250 m. Seules les routes proches sont dessinees, et seulement
# quand le joueur bouge ou tourne. Les batiments ne sont pas affiches (trop lourds).

const MAP_JSON_PATH: String = "res://assets/data/zinder_map.json"
## Origine du jeu (rond-point ELF) dans le repere de la carte : meme valeur que hud.gd
const MAP_ORIGIN: Vector2 = Vector2(-278.26, -181.95)
const CELL: float = 250.0
# classes : 0 = chemins, 1 = residentielle, 2 = trunk/secondary/tertiary, 3 = primary
const ROAD_COLORS: Array[Color] = [
    Color(0.38, 0.42, 0.48),
    Color(0.55, 0.58, 0.64),
    Color(0.82, 0.79, 0.72),
    Color(1.0, 0.72, 0.20),
]
const ROAD_WIDTHS: Array[float] = [1.0, 2.0, 3.5, 4.5]   # pixels ecran
const WATER_COLOR: Color = Color(0.20, 0.42, 0.72, 0.95)
const WATER_WIDTH: float = 2.0

@export var radius: float = 80.0
## Metres representes par pixel du radar (1.5 : un carre de 160 px montre 240 m)
@export var scale_meters_per_pixel: float = 1.5
@export var player_color: Color = Color(1.0, 1.0, 1.0, 0.95)
@export var mission_color: Color = Color(1.0, 0.9, 0.2, 0.95)
@export var background_color: Color = Color(0.06, 0.08, 0.12, 0.92)
@export var border_color: Color = Color(1.0, 1.0, 1.0, 0.5)
@export var north_color: Color = Color(1.0, 0.8, 0.2, 0.95)

var player_node: Node3D = null
var player_yaw: float = 0.0
var mission_positions: Array[Vector3] = []
var _last_pos: Vector3 = Vector3.INF
var _pts: Array = []
var _cls: PackedInt32Array = PackedInt32Array()
var _grid: Dictionary = {}
var _stamp: PackedInt32Array = PackedInt32Array()
var _frame_stamp: int = 0
var _loaded: bool = false
var _load_task: int = -1

func _ready() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    clip_contents = true
    custom_minimum_size = Vector2(radius * 2, radius * 2)
    size = custom_minimum_size
    await get_tree().process_frame
    var players = get_tree().get_nodes_in_group("player")
    if players.size() > 0:
        player_node = players[0]
    resized.connect(queue_redraw)
    _load_task = WorkerThreadPool.add_task(_load_data, false, "radar_map_load")
    queue_redraw()

func _exit_tree() -> void:
    if _load_task >= 0:
        WorkerThreadPool.wait_for_task_completion(_load_task)
        _load_task = -1

## Appele chaque frame par le HUD : ne redessine QUE si le yaw ou la position ont change.
func set_player_yaw(yaw: float) -> void:
    var moved: bool = player_node != null and player_node.global_position.distance_squared_to(_last_pos) > 0.0001
    if not moved and yaw == player_yaw:
        return
    if player_node != null:
        _last_pos = player_node.global_position
    player_yaw = yaw
    queue_redraw()

# ---------- chargement (thread de fond) ----------

func _load_data() -> void:
    var txt: String = FileAccess.get_file_as_string(MAP_JSON_PATH)
    var data: Variant = JSON.parse_string(txt)
    if not (data is Dictionary):
        push_error("Radar : zinder_map.json illisible")
        return
    var pts: Array = []
    var cls: PackedInt32Array = PackedInt32Array()
    var grid: Dictionary = {}
    for r in (data as Dictionary).get("roads", []):
        _add_stroke(pts, cls, grid, r["p"], _road_class(str(r["k"])))
    for w in (data as Dictionary).get("water", []):
        _add_stroke(pts, cls, grid, w["p"], -1)
    call_deferred("_on_data_loaded", pts, cls, grid)

func _on_data_loaded(pts: Array, cls: PackedInt32Array, grid: Dictionary) -> void:
    _pts = pts
    _cls = cls
    _grid = grid
    _stamp.resize(pts.size())
    _stamp.fill(0)
    _loaded = true
    queue_redraw()

func _road_class(k: String) -> int:
    if k.contains("primary"):
        return 3
    if k.contains("trunk") or k.contains("secondary") or k.contains("tertiary"):
        return 2
    if k.contains("residential") or k.contains("living"):
        return 1
    return 0

func _add_stroke(pts: Array, cls: PackedInt32Array, grid: Dictionary, flat: Array, c: int) -> void:
    if flat.size() < 4:
        return
    var line: PackedVector2Array = PackedVector2Array()
    line.resize(flat.size() / 2)
    for i in range(0, flat.size() - 1, 2):
        line[i / 2] = Vector2(flat[i], flat[i + 1])
    var idx: int = pts.size()
    pts.append(line)
    cls.append(c)
    _index_stroke(grid, idx, line)

func _index_stroke(grid: Dictionary, idx: int, line: PackedVector2Array) -> void:
    var seen: Dictionary = {}
    for i in line.size():
        var a: Vector2 = line[i]
        _add_cell(grid, seen, idx, a)
        if i > 0:
            var b: Vector2 = line[i - 1]
            var d: float = a.distance_to(b)
            if d > CELL * 0.5:
                var steps: int = int(d / (CELL * 0.5))
                for s in range(1, steps):
                    _add_cell(grid, seen, idx, b.lerp(a, float(s) / float(steps)))

func _add_cell(grid: Dictionary, seen: Dictionary, idx: int, p: Vector2) -> void:
    var key: Vector2i = Vector2i(floori(p.x / CELL), floori(p.y / CELL))
    if seen.has(key):
        return
    seen[key] = true
    if not grid.has(key):
        grid[key] = PackedInt32Array()
    var arr: PackedInt32Array = grid[key]
    arr.append(idx)
    grid[key] = arr

# ---------- dessin ----------

func _draw() -> void:
    var half: Vector2 = size * 0.5
    draw_rect(Rect2(Vector2.ZERO, size), background_color)
    if player_node == null:
        _draw_player_arrow(half)
        _draw_frame()
        return
    var g: Vector3 = player_node.global_position
    var player_xz: Vector2 = Vector2(g.x, g.z)
    if _loaded:
        _draw_map(player_xz + MAP_ORIGIN, half)
    draw_set_transform_matrix(Transform2D.IDENTITY)
    for mp in mission_positions:
        _draw_mission(half, player_xz, mp)
    _draw_player_arrow(half)
    _draw_north(half)
    _draw_frame()

func _draw_map(pm: Vector2, half: Vector2) -> void:
    var inv: float = 1.0 / scale_meters_per_pixel
    # point carte p -> ecran : half + rotation(yaw) * ((p - pm) / metres_par_pixel)
    var xf: Transform2D = Transform2D(player_yaw, Vector2(inv, inv), 0.0, half - (pm * inv).rotated(player_yaw))
    var reach: float = half.length() * scale_meters_per_pixel + 20.0
    var cx0: int = floori((pm.x - reach) / CELL)
    var cx1: int = floori((pm.x + reach) / CELL)
    var cy0: int = floori((pm.y - reach) / CELL)
    var cy1: int = floori((pm.y + reach) / CELL)
    _frame_stamp += 1
    var buckets: Array = [[], [], [], [], []]   # 0 = eau, 1..4 = classes de route 0..3
    for cx in range(cx0, cx1 + 1):
        for cy in range(cy0, cy1 + 1):
            var key: Vector2i = Vector2i(cx, cy)
            if not _grid.has(key):
                continue
            var ids: PackedInt32Array = _grid[key]
            for idx in ids:
                if _stamp[idx] == _frame_stamp:
                    continue
                _stamp[idx] = _frame_stamp
                buckets[_cls[idx] + 1].append(idx)
    draw_set_transform_matrix(xf)
    for b in 5:
        var c: int = b - 1
        var col: Color = WATER_COLOR if c < 0 else ROAD_COLORS[c]
        var w: float = (WATER_WIDTH if c < 0 else ROAD_WIDTHS[c]) * scale_meters_per_pixel
        for idx in buckets[b]:
            var line: PackedVector2Array = _pts[idx]
            draw_polyline(line, col, w)

func _draw_mission(half: Vector2, player_xz: Vector2, world_pos: Vector3) -> void:
    var rel: Vector2 = ((Vector2(world_pos.x, world_pos.z) - player_xz) / scale_meters_per_pixel).rotated(player_yaw)
    var lim: Vector2 = half - Vector2(8.0, 8.0)
    var k: float = maxf(absf(rel.x) / lim.x, absf(rel.y) / lim.y)
    if k > 1.0:
        rel /= k
    draw_circle(half + rel, 5.0, mission_color)

func _draw_player_arrow(center: Vector2) -> void:
    var s: float = 10.0
    var points: PackedVector2Array = PackedVector2Array([
        center + Vector2(0.0, -s),
        center + Vector2(-s * 0.6, s * 0.6),
        center + Vector2(s * 0.6, s * 0.6),
    ])
    draw_colored_polygon(points, player_color)
    var outline: PackedVector2Array = points.duplicate()
    outline.append(points[0])
    draw_polyline(outline, Color(0.0, 0.0, 0.0, 0.8), 1.5)

func _draw_north(half: Vector2) -> void:
    var d: Vector2 = Vector2(0.0, -1.0).rotated(player_yaw)
    var lim: Vector2 = half - Vector2(12.0, 12.0)
    var k: float = maxf(absf(d.x) / lim.x, absf(d.y) / lim.y)
    if k <= 0.0:
        return
    var pos: Vector2 = half + d / k
    draw_circle(pos, 9.0, Color(0.0, 0.0, 0.0, 0.55))
    var font: Font = ThemeDB.fallback_font
    var ts: Vector2 = font.get_string_size("N", HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
    draw_string(font, Vector2(pos.x - ts.x * 0.5, pos.y + font.get_ascent(14) - ts.y * 0.5), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, north_color)

func _draw_frame() -> void:
    draw_set_transform_matrix(Transform2D.IDENTITY)
    draw_rect(Rect2(Vector2.ZERO, size), border_color, false, 2.0)
