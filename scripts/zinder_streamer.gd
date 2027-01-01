extends Node3D

## Streaming des bâtiments et des routes OSM de Zinder.
## Tuiles binaires dans res://assets/data/tiles/ (produites par ~/make_tiles.py) :
## b_X_Y.bin = bâtiments (tuiles de 200 m), r_X_Y.bin = routes (tuiles de 400 m).
## Elles sont chargées autour de la caméra puis déchargées quand elles s'éloignent.
## Le maillage est construit dans un thread (WorkerThreadPool) ; un seul ajout à la scène par image.
## Les routes sont des rubans plats sans collision (le sol suffit), coupés au bord du grand cercle.
## Le sol (nœud "Ground" du parent) suit le joueur par pas de 200 m.

const KIND_BUILDINGS: int = 0
const KIND_ROADS: int = 1
## Largeur (m) par classe de route, dans l'ordre de meta.json
const ROAD_WIDTHS: Array = [18.0, 16.0, 14.0, 12.0, 10.0, 8.0, 7.0, 6.0, 5.0, 4.0, 4.0, 2.0, 2.0, 2.0, 2.0]

@export var tiles_dir: String = "res://assets/data/tiles/"
@export var tile_m: float = 200.0
@export var load_radius: float = 450.0
@export var unload_radius: float = 650.0
@export var ring_clear: float = 36.0
@export var height_min: float = 4.0
@export var height_max: float = 7.5
@export var ground_y: float = 0.0
@export var seed_value: int = 4242
## Maisons réalistes dans toute la ville, en niveaux de détail qui suivent le joueur :
## détail complet près du joueur (et dans la zone ELF), toit + porte + fenêtres à
## mi-distance, volumes aux couleurs réalistes au-delà, pour les performances.
@export var realistic_houses: bool = true
@export var detail_radius: float = 260.0          # zone ELF toujours en détail complet
@export var full_detail_radius: float = 190.0     # détail complet autour du joueur
@export var medium_detail_radius: float = 340.0   # détail moyen autour du joueur
@export var rebuild_move_threshold: float = 100.0 # déplacement avant re-détaillage des tuiles
@export var max_jobs: int = 2
@export var follow_ground: bool = true
@export var build_roads: bool = true
@export var road_tile_m: float = 400.0
@export var road_material: Material
@export var road_uv_m: float = 5.408
@export var clip_radius: float = 30.0
@export var surface_y: float = 0.03
@export var default_road_width: float = 6.0

class TileJob extends RefCounted:
    var kind: int = 0
    var key: Vector2i = Vector2i.ZERO
    var task_id: int = -1
    var verts := PackedVector3Array()
    var normals := PackedVector3Array()
    var colors := PackedColorArray()
    var uvs := PackedVector2Array()
    var walls := PackedVector3Array()
    var kept: int = 0
    var skipped: int = 0
    var focus: Vector2 = Vector2.ZERO   # position du joueur au lancement du job (LOD)

var _material: StandardMaterial3D
var _palette: Array[Color] = [
    Color(0.58, 0.45, 0.30), Color(0.54, 0.41, 0.27), Color(0.64, 0.53, 0.39),
    Color(0.50, 0.35, 0.24), Color(0.66, 0.60, 0.50),
]
## Styles de la zone détaillée : 0 maison, 1 boutique, 2 Birni (banco), 3 immeuble R+1.
const KIND_HOUSE: int = 0
const KIND_SHOP: int = 1
const KIND_BIRNI: int = 2
const KIND_FLATS: int = 3
const KIND_MOSQUE: int = 4
## Grande Mosquée de Zinder (repère de la carte converti en coordonnées jeu).
const MOSQUE_CENTER := Vector2(1699.0, 1431.0)
## Centre de Birni, la vieille ville (maisons banco plus fréquentes autour).
const BIRNI_CENTER := Vector2(1294.0, 1243.0)
const HOUSE_WALLS: Array[Color] = [
    Color(0.58, 0.45, 0.30), Color(0.66, 0.55, 0.39), Color(0.55, 0.40, 0.26),
    Color(0.68, 0.60, 0.48), Color(0.62, 0.50, 0.40), Color(0.58, 0.52, 0.40),
    Color(0.60, 0.56, 0.48), Color(0.64, 0.53, 0.46),
]
const BIRNI_WALLS: Array[Color] = [
    Color(0.50, 0.32, 0.19), Color(0.56, 0.37, 0.22), Color(0.44, 0.27, 0.16),
]
const ACCENTS: Array[Color] = [
    Color(0.10, 0.42, 0.34), Color(0.12, 0.34, 0.62), Color(0.68, 0.20, 0.14),
    Color(0.85, 0.52, 0.12), Color(0.32, 0.22, 0.48), Color(0.16, 0.50, 0.58),
]
const ROOF_TINS: Array[Color] = [
    Color(0.31, 0.31, 0.31), Color(0.37, 0.33, 0.29), Color(0.43, 0.31, 0.23),
    Color(0.33, 0.28, 0.25), Color(0.27, 0.32, 0.36),
]
var _tiles: Dictionary = {}     # Vector3i(x, y, genre) -> Node
var _jobs: Dictionary = {}      # Vector3i -> TileJob
var _missing: Dictionary = {}   # Vector3i -> true (pas de fichier ou tuile vide)
var _queue: Array[Vector3i] = []
var _rebuild_queue: Array[Vector3i] = []
var _tile_focus: Dictionary = {}   # Vector3i -> Vector2, focus au moment de la construction
var _timer: float = 0.0
var _ground: Node3D = null


func _ready() -> void:
    _material = StandardMaterial3D.new()
    _material.vertex_color_use_as_albedo = true
    _material.roughness = 1.0
    if road_material == null:
        var rm := StandardMaterial3D.new()
        rm.albedo_color = Color(0.17, 0.17, 0.18)
        rm.roughness = 1.0
        road_material = rm
    var parent: Node = get_parent()
    if parent != null:
        _ground = parent.get_node_or_null("Ground") as Node3D


func _exit_tree() -> void:
    for job: TileJob in _jobs.values():
        WorkerThreadPool.wait_for_task_completion(job.task_id)
    _jobs.clear()


func _process(delta: float) -> void:
    _collect_finished()
    _timer -= delta
    if _timer <= 0.0:
        _timer = 0.4
        _refresh()
    _start_jobs()


func _focus() -> Vector2:
    var cam: Camera3D = get_viewport().get_camera_3d()
    if cam != null:
        return Vector2(cam.global_position.x, cam.global_position.z)
    return Vector2.ZERO


func _size_of(kind: int) -> float:
    return road_tile_m if kind == KIND_ROADS else tile_m


func _tile_path(ck: Vector3i) -> String:
    var prefix: String = "r_" if ck.z == KIND_ROADS else "b_"
    return tiles_dir + ("%s%d_%d.bin" % [prefix, ck.x, ck.y])


func _dist_to_tile(p: Vector2, k: Vector2i, tsize: float) -> float:
    var x0: float = float(k.x) * tsize
    var y0: float = float(k.y) * tsize
    var dx: float = maxf(maxf(x0 - p.x, p.x - (x0 + tsize)), 0.0)
    var dy: float = maxf(maxf(y0 - p.y, p.y - (y0 + tsize)), 0.0)
    return sqrt(dx * dx + dy * dy)


func _by_dist(a: Array, b: Array) -> bool:
    return float(a[0]) < float(b[0])


func _refresh() -> void:
    var p: Vector2 = _focus()
    if follow_ground and _ground != null:
        var gx: float = snappedf(p.x, 200.0)
        var gz: float = snappedf(p.y, 200.0)
        if not is_equal_approx(_ground.global_position.x, gx) or not is_equal_approx(_ground.global_position.z, gz):
            _ground.global_position = Vector3(gx, 0.0, gz)

    # déchargement des tuiles éloignées
    for old_key: Vector3i in _tiles.keys():
        var old_d: float = _dist_to_tile(p, Vector2i(old_key.x, old_key.y), _size_of(old_key.z))
        if old_d > unload_radius:
            (_tiles[old_key] as Node).queue_free()
            _tiles.erase(old_key)
            _tile_focus.erase(old_key)

    # Tuiles de bâtiments à re-détailler : le joueur s'est déplacé, le niveau de
    # détail doit le suivre. L'ancienne tuile reste affichée jusqu'à remplacement.
    _rebuild_queue.clear()
    if realistic_houses:
        var candidates: Array = []
        for key: Vector3i in _tiles.keys():
            if key.z != KIND_BUILDINGS or _jobs.has(key):
                continue
            var built_focus: Vector2 = _tile_focus.get(key, p)
            if built_focus.distance_to(p) <= rebuild_move_threshold:
                continue
            var d: float = _dist_to_tile(p, Vector2i(key.x, key.y), tile_m)
            if d <= medium_detail_radius + tile_m:
                candidates.append([d, key])
        candidates.sort_custom(_by_dist)
        for c: Array in candidates:
            _rebuild_queue.append(c[1])

    # tuiles à charger (bâtiments et routes), les plus proches d'abord
    var kinds: Array[int] = [KIND_BUILDINGS]
    if build_roads:
        kinds.append(KIND_ROADS)
    var wanted: Array = []
    for kind: int in kinds:
        var tsize: float = _size_of(kind)
        var span: int = int(ceil(load_radius / tsize)) + 1
        var c := Vector2i(floori(p.x / tsize), floori(p.y / tsize))
        for ty in range(c.y - span, c.y + span + 1):
            for tx in range(c.x - span, c.x + span + 1):
                var ck := Vector3i(tx, ty, kind)
                if _tiles.has(ck) or _jobs.has(ck) or _missing.has(ck):
                    continue
                var d: float = _dist_to_tile(p, Vector2i(tx, ty), tsize)
                if d > load_radius:
                    continue
                if not FileAccess.file_exists(_tile_path(ck)):
                    _missing[ck] = true
                    continue
                wanted.append([d, ck])
    wanted.sort_custom(_by_dist)
    _queue.clear()
    for w: Array in wanted:
        _queue.append(w[1])


func _start_jobs() -> void:
    while _jobs.size() < max_jobs and not _rebuild_queue.is_empty():
        var rck: Vector3i = _rebuild_queue.pop_front()
        if _jobs.has(rck) or not _tiles.has(rck):
            continue
        _launch_job(rck)
    while _jobs.size() < max_jobs and not _queue.is_empty():
        var ck: Vector3i = _queue.pop_front()
        if _tiles.has(ck) or _jobs.has(ck):
            continue
        _launch_job(ck)


func _launch_job(ck: Vector3i) -> void:
    var job := TileJob.new()
    job.kind = ck.z
    job.key = Vector2i(ck.x, ck.y)
    job.focus = _focus()
    job.task_id = WorkerThreadPool.add_task(_build_job.bind(job))
    _jobs[ck] = job


## Au plus une tuile terminée ajoutée à la scène par image
func _collect_finished() -> void:
    for ck: Vector3i in _jobs.keys():
        var job: TileJob = _jobs[ck]
        if not WorkerThreadPool.is_task_completed(job.task_id):
            continue
        WorkerThreadPool.wait_for_task_completion(job.task_id)
        _jobs.erase(ck)
        _commit(job)
        return


func _commit(job: TileJob) -> void:
    var ck := Vector3i(job.key.x, job.key.y, job.kind)
    if job.verts.is_empty():
        _missing[ck] = true
        return
    var arrays: Array = []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = job.verts
    arrays[Mesh.ARRAY_NORMAL] = job.normals
    if job.kind == KIND_ROADS:
        arrays[Mesh.ARRAY_TEX_UV] = job.uvs
    else:
        arrays[Mesh.ARRAY_COLOR] = job.colors
    var mesh := ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

    if job.kind == KIND_ROADS:
        var rmi := MeshInstance3D.new()
        rmi.name = "Route_%d_%d" % [job.key.x, job.key.y]
        rmi.mesh = mesh
        rmi.material_override = road_material
        rmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        add_child(rmi)
        _tiles[ck] = rmi
        return

    var body := StaticBody3D.new()
    body.name = "Tuile_%d_%d" % [job.key.x, job.key.y]
    var mi := MeshInstance3D.new()
    mi.mesh = mesh
    mi.material_override = _material
    body.add_child(mi)
    if not job.walls.is_empty():
        var shape := ConcavePolygonShape3D.new()
        shape.set_faces(job.walls)
        var cs := CollisionShape3D.new()
        cs.shape = shape
        body.add_child(cs)
    add_child(body)
    if _tiles.has(ck):
        (_tiles[ck] as Node).queue_free()   # re-détaillage : remplace l'ancienne tuile
    _tiles[ck] = body
    _tile_focus[ck] = job.focus


# ------------------------------------------------------------------ thread de construction

func _build_job(job: TileJob) -> void:
    if job.kind == KIND_ROADS:
        _build_roads_job(job)
    else:
        _build_buildings_job(job)


func _build_buildings_job(job: TileJob) -> void:
    var buf: PackedByteArray = FileAccess.get_file_as_bytes(_tile_path(Vector3i(job.key.x, job.key.y, KIND_BUILDINGS)))
    if buf.size() < 4:
        return
    var n: int = buf.decode_u32(0)
    var head: int = 4 + 4 * n
    if n <= 0 or buf.size() < head:
        return
    var coords: PackedFloat32Array = buf.slice(head).to_float32_array()
    var rng := RandomNumberGenerator.new()
    rng.seed = hash(Vector3i(job.key.x, job.key.y, seed_value))
    var cursor: int = 0
    for i in range(n):
        var cnt: int = buf.decode_u32(4 + 4 * i)
        if (cursor + cnt) * 2 > coords.size():
            break
        var poly := PackedVector2Array()
        poly.resize(cnt)
        for j in range(cnt):
            poly[j] = Vector2(coords[(cursor + j) * 2], coords[(cursor + j) * 2 + 1])
        cursor += cnt
        if not _accept(poly):
            job.skipped += 1
            continue
        var h: float = rng.randf_range(height_min, height_max)
        var col: Color = _palette[rng.randi() % _palette.size()]
        var style: Dictionary = {}
        var centroid: Vector2 = _centroid(poly)
        var area: float = absf(_signed_area(poly))
        if realistic_houses and area >= 12.0:
            # Style réaliste partout (hauteur + couleurs), détail selon la distance
            # au joueur : 2 = complet, 1 = moyen, 0 = volume simple.
            style = _house_style(centroid, area)
            var level: int = 0
            if centroid.length() <= detail_radius or centroid.distance_to(job.focus) <= full_detail_radius:
                level = 2
            elif centroid.distance_to(job.focus) <= medium_detail_radius:
                level = 1
            if area > 1000.0 and centroid.distance_to(MOSQUE_CENTER) < 80.0:
                # Grande Mosquée : architecture soudano-sahélienne dédiée, toujours détaillée.
                style["kind"] = KIND_MOSQUE
                style["height"] = 8.5
                style["wall"] = Color(0.56, 0.39, 0.24)
                style["accent"] = Color(0.08, 0.36, 0.26)
                style["tin_roof"] = false
                style["roof_color"] = Color(0.47, 0.32, 0.20)
                level = 2
            style["level"] = level
            h = float(style["height"])
            col = style["wall"]
        if _extrude(job, poly, h, col, style):
            job.kept += 1
        else:
            job.skipped += 1


func _signed_area(poly: PackedVector2Array) -> float:
    var s: float = 0.0
    var n: int = poly.size()
    for i in range(n):
        var a: Vector2 = poly[i]
        var b: Vector2 = poly[(i + 1) % n]
        s += a.x * b.y - b.x * a.y
    return s * 0.5


func _accept(poly: PackedVector2Array) -> bool:
    if poly.size() < 3:
        return false
    for p in poly:
        if p.length() < ring_clear:
            return false
    return true


func _centroid(poly: PackedVector2Array) -> Vector2:
    var twice_area: float = 0.0
    var c := Vector2.ZERO
    var n: int = poly.size()
    for i in range(n):
        var a: Vector2 = poly[i]
        var b: Vector2 = poly[(i + 1) % n]
        var cross: float = a.x * b.y - b.x * a.y
        twice_area += cross
        c += (a + b) * cross
    if absf(twice_area) < 0.001:
        var avg := Vector2.ZERO
        for p in poly:
            avg += p
        return avg / maxf(float(n), 1.0)
    return c / (3.0 * twice_area)


## Choisit un type de bâtiment plausible pour Zinder, de façon déterministe :
## la même maison garde le même style à chaque chargement de tuile.
func _house_style(centroid: Vector2, area: float) -> Dictionary:
    var rng := RandomNumberGenerator.new()
    rng.seed = hash(Vector3i(int(round(centroid.x * 10.0)), int(round(centroid.y * 10.0)), seed_value))
    # Distance aux deux grands axes qui partent du rond-point ELF.
    var axis_dist: float = minf(absf(centroid.x), absf(centroid.y))
    var kind: int = KIND_HOUSE
    var roll: float = rng.randf()
    if area >= 70.0 and axis_dist < 58.0 and roll < 0.55:
        kind = KIND_SHOP
    elif area >= 150.0 and roll < 0.40:
        kind = KIND_SHOP
    elif area >= 70.0 and roll < 0.16:
        kind = KIND_SHOP   # boutiques de quartier, partout dans la ville
    elif area >= 35.0 and area <= 150.0 and roll < 0.72 and rng.randf() < (0.55 if centroid.distance_to(BIRNI_CENTER) < 750.0 else 0.24):
        kind = KIND_BIRNI
    elif area >= 85.0 and rng.randf() < 0.34:
        kind = KIND_FLATS

    var height: float
    match kind:
        KIND_SHOP:
            height = rng.randf_range(3.6, 4.6) if area < 180.0 else rng.randf_range(4.2, 7.0)
        KIND_BIRNI:
            height = rng.randf_range(3.2, 4.4)
        KIND_FLATS:
            height = rng.randf_range(5.9, 6.9)
        _:
            # La plupart des emprises OSM du quartier sont de petites maisons basses.
            height = rng.randf_range(2.8, 3.5) if area < 55.0 else rng.randf_range(3.1, 4.2)

    var wall: Color
    if kind == KIND_BIRNI:
        wall = BIRNI_WALLS[rng.randi() % BIRNI_WALLS.size()]
    else:
        wall = HOUSE_WALLS[rng.randi() % HOUSE_WALLS.size()]
    # Légère variation par maison pour éviter l'effet « copier-coller ».
    var shade: float = rng.randf_range(0.94, 1.05)
    wall = Color(minf(wall.r * shade, 1.0), minf(wall.g * shade, 1.0), minf(wall.b * shade, 1.0))

    var tin_roof: bool = kind == KIND_HOUSE and rng.randf() < 0.55
    return {
        "kind": kind,
        "height": height,
        "wall": wall,
        "accent": ACCENTS[rng.randi() % ACCENTS.size()],
        "tin_roof": tin_roof,
        "roof_color": ROOF_TINS[rng.randi() % ROOF_TINS.size()] if tin_roof else wall.darkened(0.34),
        "area": area,
        "centroid": centroid,
        "rng": rng,
    }


## Ordonne un triangle pour que sa face avant regarde dans la direction n.
func _tri(job: TileJob, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color, is_wall: bool) -> void:
    if (c - a).cross(b - a).dot(n) < 0.0:
        var t: Vector3 = b
        b = c
        c = t
    job.verts.append(a)
    job.verts.append(b)
    job.verts.append(c)
    for i in range(3):
        job.normals.append(n)
        job.colors.append(col)
    if is_wall:
        job.walls.append(a)
        job.walls.append(b)
        job.walls.append(c)


func _extrude(job: TileJob, poly: PackedVector2Array, h: float, col: Color, style: Dictionary = {}) -> bool:
    var pts := PackedVector2Array()
    if _signed_area(poly) < 0.0:
        for i in range(poly.size() - 1, -1, -1):
            pts.append(poly[i])
    else:
        pts = poly
    var tris: PackedInt32Array = Geometry2D.triangulate_polygon(pts)
    if tris.is_empty():
        return false

    var detailed: bool = not style.is_empty() and int(style.get("level", 2)) > 0
    var top: float = ground_y + h
    var roof_col: Color = style["roof_color"] if detailed else col.darkened(0.15)
    # Toit en tôle : plateau rentré vers le centre + pans inclinés tout autour.
    # Réservé aux emprises convexes (la majorité des maisons) pour rester propre.
    var tin_roof: bool = detailed and bool(style["tin_roof"]) and _is_convex(pts)
    var roof_pts: PackedVector2Array = pts
    var roof_y: float = top
    if tin_roof:
        var centroid: Vector2 = style["centroid"]
        roof_pts = PackedVector2Array()
        for p in pts:
            roof_pts.append(centroid + (p - centroid) * 0.80)
        roof_y = top + 0.80
        var roof_tris: PackedInt32Array = Geometry2D.triangulate_polygon(roof_pts)
        if roof_tris.is_empty():
            tin_roof = false
            roof_pts = pts
            roof_y = top
        else:
            tris = roof_tris
    for k in range(0, tris.size(), 3):
        var a: Vector2 = roof_pts[tris[k]]
        var b: Vector2 = roof_pts[tris[k + 1]]
        var c: Vector2 = roof_pts[tris[k + 2]]
        _tri(job, Vector3(a.x, roof_y, a.y), Vector3(b.x, roof_y, b.y), Vector3(c.x, roof_y, c.y), Vector3.UP, roof_col, false)
    if tin_roof:
        var rn: int = pts.size()
        for i in range(rn):
            var p1: Vector2 = pts[i]
            var p2: Vector2 = pts[(i + 1) % rn]
            var q1: Vector2 = roof_pts[i]
            var q2: Vector2 = roof_pts[(i + 1) % rn]
            var d: Vector2 = p2 - p1
            if d.length() < 0.05:
                continue
            var n2: Vector2 = Vector2(d.y, -d.x).normalized()
            var nrm := Vector3(n2.x, 0.55, n2.y).normalized()
            _quad3(job, Vector3(p1.x, top, p1.y), Vector3(p2.x, top, p2.y),
                    Vector3(q2.x, roof_y, q2.y), Vector3(q1.x, roof_y, q1.y), nrm, roof_col)

    var n: int = pts.size()
    for i in range(n):
        var p1: Vector2 = pts[i]
        var p2: Vector2 = pts[(i + 1) % n]
        var d: Vector2 = p2 - p1
        var edge_len: float = d.length()
        if edge_len < 0.05:
            continue
        var u: Vector2 = d / edge_len
        var n2: Vector2 = Vector2(u.y, -u.x)
        var nrm: Vector3 = Vector3(n2.x, 0.0, n2.y)
        var b1 := Vector3(p1.x, ground_y, p1.y)
        var b2 := Vector3(p2.x, ground_y, p2.y)
        var t1 := Vector3(p1.x, top, p1.y)
        var t2 := Vector3(p2.x, top, p2.y)
        if detailed:
            # Collision pleine hauteur, indépendante des bandes visuelles du mur.
            job.walls.append_array(PackedVector3Array([b1, b2, t2, b1, t2, t1]))
            # Soubassement terreux, mur principal, corniche claire.
            _wall_quad(job, p1, u, n2, edge_len * 0.5, edge_len, ground_y, ground_y + 0.45, 0.012, col.darkened(0.28))
            _wall_quad(job, p1, u, n2, edge_len * 0.5, edge_len, ground_y + 0.45, top - 0.28, 0.0, col)
            _wall_quad(job, p1, u, n2, edge_len * 0.5, edge_len, top - 0.28, top, 0.018, col.lightened(0.10))
        else:
            _tri(job, b1, b2, t2, nrm, col, true)
            _tri(job, b1, t2, t1, nrm, col, true)

    if detailed:
        _add_house_details(job, pts, h, col, style, tin_roof)
    return true


func _is_convex(pts: PackedVector2Array) -> bool:
    var sign_value: float = 0.0
    var n: int = pts.size()
    for i in range(n):
        var a: Vector2 = pts[i]
        var b: Vector2 = pts[(i + 1) % n]
        var c: Vector2 = pts[(i + 2) % n]
        var cross: float = (b - a).cross(c - b)
        if absf(cross) < 0.001:
            continue
        if sign_value == 0.0:
            sign_value = signf(cross)
        elif signf(cross) != sign_value:
            return false
    return true


## Façade principale : grand côté tourné vers l'axe de rue le plus proche.
func _front_edge(pts: PackedVector2Array, centroid: Vector2) -> int:
    var desired: Vector2
    if absf(centroid.x) < absf(centroid.y):
        desired = Vector2(-signf(centroid.x), 0.0)
    else:
        desired = Vector2(0.0, -signf(centroid.y))
    var to_origin: Vector2 = -centroid.normalized() if centroid.length() > 0.1 else Vector2.ZERO
    var best: int = 0
    var best_score: float = -INF
    var n: int = pts.size()
    for i in range(n):
        var d: Vector2 = pts[(i + 1) % n] - pts[i]
        var edge_len: float = d.length()
        if edge_len < 0.05:
            continue
        var u: Vector2 = d / edge_len
        var n2 := Vector2(u.y, -u.x)
        var score: float = edge_len * 0.7 + 6.0 * n2.dot(desired) + 2.0 * n2.dot(to_origin)
        if score > best_score:
            best_score = score
            best = i
    return best


func _wall_point(p1: Vector2, u: Vector2, n2: Vector2, s: float, y: float, offset: float) -> Vector3:
    var p: Vector2 = p1 + u * s + n2 * offset
    return Vector3(p.x, y, p.y)


## Quadrilatère a, b, c, d (bas-gauche, bas-droit, haut-droit, haut-gauche).
func _quad3(job: TileJob, a: Vector3, b: Vector3, c: Vector3, d: Vector3, nrm: Vector3, col: Color) -> void:
    _tri(job, a, b, c, nrm, col, false)
    _tri(job, a, c, d, nrm, col, false)


func _wall_quad(job: TileJob, p1: Vector2, u: Vector2, n2: Vector2, center_s: float, width: float,
        y0: float, y1: float, offset: float, col: Color) -> void:
    if width <= 0.0 or y1 <= y0:
        return
    var s0: float = center_s - width * 0.5
    var s1: float = center_s + width * 0.5
    _quad3(job,
            _wall_point(p1, u, n2, s0, y0, offset),
            _wall_point(p1, u, n2, s1, y0, offset),
            _wall_point(p1, u, n2, s1, y1, offset),
            _wall_point(p1, u, n2, s0, y1, offset),
            Vector3(n2.x, 0.0, n2.y), col)


## Petit volume collé à un mur : marche, climatiseur, poutre toron, poteau d'auvent…
func _box_wall(job: TileJob, p1: Vector2, u: Vector2, n2: Vector2, center_s: float, width: float,
        off0: float, off1: float, y0: float, y1: float, col: Color) -> void:
    var s0: float = center_s - width * 0.5
    var s1: float = center_s + width * 0.5
    # Face avant
    _quad3(job, _wall_point(p1, u, n2, s0, y0, off1), _wall_point(p1, u, n2, s1, y0, off1),
            _wall_point(p1, u, n2, s1, y1, off1), _wall_point(p1, u, n2, s0, y1, off1),
            Vector3(n2.x, 0.0, n2.y), col)
    # Dessus
    _quad3(job, _wall_point(p1, u, n2, s0, y1, off0), _wall_point(p1, u, n2, s1, y1, off0),
            _wall_point(p1, u, n2, s1, y1, off1), _wall_point(p1, u, n2, s0, y1, off1),
            Vector3.UP, col.lightened(0.06))
    # Côtés
    _quad3(job, _wall_point(p1, u, n2, s0, y0, off0), _wall_point(p1, u, n2, s0, y0, off1),
            _wall_point(p1, u, n2, s0, y1, off1), _wall_point(p1, u, n2, s0, y1, off0),
            Vector3(-u.x, 0.0, -u.y), col.darkened(0.08))
    _quad3(job, _wall_point(p1, u, n2, s1, y0, off1), _wall_point(p1, u, n2, s1, y0, off0),
            _wall_point(p1, u, n2, s1, y1, off0), _wall_point(p1, u, n2, s1, y1, off1),
            Vector3(u.x, 0.0, u.y), col.darkened(0.08))


func _add_window(job: TileJob, p1: Vector2, u: Vector2, n2: Vector2, s: float, y_center: float,
        kind: int, accent: Color, rng: RandomNumberGenerator, full_detail: bool = true) -> void:
    var birni: bool = kind == KIND_BIRNI
    var w: float = 0.58 if birni else 0.92
    var hh: float = 0.88 if birni else 1.18
    var frame_col: Color = Color(0.30, 0.20, 0.12) if birni else Color(0.76, 0.74, 0.68)
    _wall_quad(job, p1, u, n2, s, w, y_center - hh * 0.5, y_center + hh * 0.5, 0.035, frame_col)
    var glass := Color(0.08, 0.13, 0.17).lightened(rng.randf_range(0.0, 0.10))
    _wall_quad(job, p1, u, n2, s, w - 0.18, y_center - hh * 0.5 + 0.09, y_center + hh * 0.5 - 0.09, 0.055, glass)
    # Croisillons
    _wall_quad(job, p1, u, n2, s, 0.05, y_center - hh * 0.5 + 0.09, y_center + hh * 0.5 - 0.09, 0.07, frame_col.darkened(0.15))
    _wall_quad(job, p1, u, n2, s, w - 0.18, y_center - 0.025, y_center + 0.025, 0.07, frame_col.darkened(0.15))
    # Appui de fenêtre
    _wall_quad(job, p1, u, n2, s, w + 0.24, y_center - hh * 0.5 - 0.09, y_center - hh * 0.5, 0.075, Color(0.55, 0.51, 0.45))
    if birni:
        _wall_quad(job, p1, u, n2, s, w + 0.32, y_center + hh * 0.5, y_center + hh * 0.5 + 0.15, 0.06, Color(0.34, 0.22, 0.13))
    elif full_detail and rng.randf() < 0.52:
        # Volets métalliques colorés, ouverts contre le mur.
        var shutter: Color = accent.darkened(rng.randf_range(0.0, 0.18))
        _wall_quad(job, p1, u, n2, s - w * 0.5 - 0.19, 0.34, y_center - hh * 0.5, y_center + hh * 0.5, 0.045, shutter)
        _wall_quad(job, p1, u, n2, s + w * 0.5 + 0.19, 0.34, y_center - hh * 0.5, y_center + hh * 0.5, 0.045, shutter)


func _add_shopfront(job: TileJob, p1: Vector2, u: Vector2, n2: Vector2, center_s: float, width: float,
        h: float, accent: Color, rng: RandomNumberGenerator, level: int = 2) -> void:
    var top: float = ground_y + h
    # Rideau métallique avec lamelles.
    _wall_quad(job, p1, u, n2, center_s, width, ground_y + 0.12, ground_y + 2.65, 0.045, Color(0.40, 0.44, 0.47))
    var slat_y: float = ground_y + 0.42
    while slat_y < ground_y + 2.60:
        _wall_quad(job, p1, u, n2, center_s, width, slat_y, slat_y + 0.035, 0.06, Color(0.38, 0.42, 0.45))
        slat_y += 0.30
    _wall_quad(job, p1, u, n2, center_s - width * 0.5, 0.10, ground_y + 0.10, ground_y + 2.72, 0.07, accent.darkened(0.15))
    _wall_quad(job, p1, u, n2, center_s + width * 0.5, 0.10, ground_y + 0.10, ground_y + 2.72, 0.07, accent.darkened(0.15))
    # Enseigne peinte (bandes blanches abstraites en guise de lettrage).
    var sign_y1: float = minf(top - 0.18, ground_y + 3.42) if level >= 2 else ground_y
    var sign_y0: float = sign_y1 - 0.56
    if sign_y0 > ground_y + 2.78:
        _wall_quad(job, p1, u, n2, center_s, width + 0.50, sign_y0, sign_y1, 0.06, accent)
        var letter_s: float = center_s - width * 0.36
        while letter_s < center_s + width * 0.34:
            var letter_w: float = rng.randf_range(0.16, 0.42)
            _wall_quad(job, p1, u, n2, letter_s + letter_w * 0.5, letter_w,
                    sign_y0 + 0.17, sign_y1 - 0.17, 0.08, Color(0.84, 0.82, 0.75))
            letter_s += letter_w + rng.randf_range(0.10, 0.24)
    if level < 2:
        return   # niveau moyen : rideau métallique seul, sans enseigne ni auvent
    # Auvent rayé incliné + poteaux.
    var awning_w: float = width + 0.70
    var segments: int = 6
    var seg_w: float = awning_w / float(segments)
    var nrm := Vector3(n2.x, 0.45, n2.y).normalized()
    for i in range(segments):
        var s0: float = center_s - awning_w * 0.5 + seg_w * float(i)
        var s1: float = s0 + seg_w
        var stripe: Color = accent if i % 2 == 0 else Color(0.80, 0.78, 0.71)
        _quad3(job,
                _wall_point(p1, u, n2, s0, ground_y + 2.78, 0.05),
                _wall_point(p1, u, n2, s1, ground_y + 2.78, 0.05),
                _wall_point(p1, u, n2, s1, ground_y + 2.34, 1.25),
                _wall_point(p1, u, n2, s0, ground_y + 2.34, 1.25),
                nrm, stripe)
    for side_s in [center_s - awning_w * 0.5 + 0.08, center_s + awning_w * 0.5 - 0.08]:
        _box_wall(job, p1, u, n2, side_s, 0.07, 1.16, 1.23, ground_y, ground_y + 2.34, Color(0.30, 0.30, 0.32))


## Portes, fenêtres, muret de toit, réservoir d'eau… sur une emprise OSM.
func _add_house_details(job: TileJob, pts: PackedVector2Array, h: float, col: Color,
        style: Dictionary, tin_roof: bool) -> void:
    var rng: RandomNumberGenerator = style["rng"]
    var kind: int = int(style["kind"])
    var level: int = int(style.get("level", 2))
    if kind == KIND_MOSQUE:
        _add_mosque_details(job, pts, h, col, style)
        return
    var accent: Color = style["accent"]
    var roof_color: Color = style["roof_color"]
    var centroid: Vector2 = style["centroid"]
    var top: float = ground_y + h
    var n: int = pts.size()
    var front: int = _front_edge(pts, centroid)

    # Emplacement de la porte et, pour une boutique, du rideau métallique.
    var fp1: Vector2 = pts[front]
    var fp2: Vector2 = pts[(front + 1) % n]
    var front_len: float = fp1.distance_to(fp2)
    var is_shop: bool = kind == KIND_SHOP and front_len > 6.0
    var shop_center: float = front_len * 0.40
    var shop_width: float = minf(6.0, front_len * 0.52)
    var door_w: float = 1.25 if kind == KIND_BIRNI else 1.05
    var door_s: float = front_len * 0.82 if is_shop else front_len * rng.randf_range(0.38, 0.62)
    door_s = clampf(door_s, door_w * 0.5 + 0.25, maxf(front_len - door_w * 0.5 - 0.25, door_w * 0.5 + 0.25))

    for i in range(n):
        var p1: Vector2 = pts[i]
        var p2: Vector2 = pts[(i + 1) % n]
        var d: Vector2 = p2 - p1
        var edge_len: float = d.length()
        if edge_len < 1.2:
            continue
        var u: Vector2 = d / edge_len
        var n2 := Vector2(u.y, -u.x)

        # Traces d'usure discrètes sur les murs.
        if level >= 2 and edge_len > 4.0:
            for patch in range(rng.randi_range(0, 2)):
                var patch_w: float = rng.randf_range(0.6, 1.8)
                var patch_s: float = rng.randf_range(patch_w * 0.5 + 0.2, edge_len - patch_w * 0.5 - 0.2)
                var patch_y0: float = ground_y + rng.randf_range(0.45, maxf(h - 1.4, 0.6))
                _wall_quad(job, p1, u, n2, patch_s, patch_w, patch_y0,
                        minf(patch_y0 + rng.randf_range(0.5, 1.3), top - 0.30), 0.016, col.darkened(0.07))

        # Fenêtres : un rang par niveau, réparties le long de chaque mur.
        var rows: Array[float] = [ground_y + 1.78]
        if h > 5.2:
            rows.append(ground_y + 4.62)
        var count: int = int(floor((edge_len - 1.0) / 2.9))
        if edge_len >= 3.2:
            count = maxi(count, 1)
        for row in range(rows.size()):
            for w_i in range(count):
                var s: float
                if count == 1:
                    s = edge_len * 0.5
                else:
                    s = 1.15 + (edge_len - 2.30) * float(w_i) / float(count - 1)
                if i == front and row == 0:
                    if absf(s - door_s) < door_w * 0.5 + 0.75:
                        continue
                    if is_shop and absf(s - shop_center) < shop_width * 0.5 + 0.65:
                        continue
                _add_window(job, p1, u, n2, s, rows[row], kind, accent, rng, level >= 2)

        # Poutres toron saillantes des maisons Birni, sur la façade.
        if level >= 2 and kind == KIND_BIRNI and i == front:
            var beam_s: float = 0.8
            while beam_s < edge_len - 0.6:
                _box_wall(job, p1, u, n2, beam_s, 0.15, 0.0, 0.52, top - 0.58, top - 0.40, Color(0.34, 0.22, 0.13))
                beam_s += 1.15

        # Climatiseur mural occasionnel (boutiques et immeubles).
        if level >= 2 and (kind == KIND_SHOP or kind == KIND_FLATS) and edge_len > 5.0 and rng.randf() < 0.28:
            var ac_s: float = rng.randf_range(1.2, edge_len - 1.2)
            var ac_y: float = ground_y + (4.15 if h > 5.2 else 2.85)
            _box_wall(job, p1, u, n2, ac_s, 0.85, 0.0, 0.38, ac_y, ac_y + 0.62, Color(0.58, 0.60, 0.60))

        # Muret de terrasse ou bandeau de toit en tôle.
        if tin_roof:
            _wall_quad(job, p1, u, n2, edge_len * 0.5, edge_len, top - 0.22, top, 0.07,
                    roof_color.darkened(0.18))
        else:
            _wall_quad(job, p1, u, n2, edge_len * 0.5, edge_len, top, top + 0.34, 0.025, col.lightened(0.05))
            _quad3(job,
                    _wall_point(p1, u, n2, 0.0, top + 0.34, -0.14),
                    _wall_point(p1, u, n2, edge_len, top + 0.34, -0.14),
                    _wall_point(p1, u, n2, edge_len, top + 0.34, 0.05),
                    _wall_point(p1, u, n2, 0.0, top + 0.34, 0.05),
                    Vector3.UP, col.lightened(0.12))

    # Porte principale : encadrement, battant métallique coloré, marche.
    var fu: Vector2 = (fp2 - fp1) / maxf(front_len, 0.001)
    var fn2 := Vector2(fu.y, -fu.x)
    var door_h: float = 2.25 if kind == KIND_BIRNI else 2.12
    _wall_quad(job, fp1, fu, fn2, door_s, door_w + 0.24, ground_y, ground_y + door_h + 0.14, 0.04,
            Color(0.34, 0.22, 0.13) if kind == KIND_BIRNI else Color(0.74, 0.72, 0.66))
    _wall_quad(job, fp1, fu, fn2, door_s, door_w, ground_y + 0.04, ground_y + door_h, 0.065, accent)
    _wall_quad(job, fp1, fu, fn2, door_s, 0.045, ground_y + 0.10, ground_y + door_h - 0.08, 0.085, accent.darkened(0.30))
    _wall_quad(job, fp1, fu, fn2, door_s, door_w - 0.16, ground_y + door_h * 0.52, ground_y + door_h * 0.52 + 0.045, 0.085, accent.darkened(0.30))
    _wall_quad(job, fp1, fu, fn2, door_s + door_w * 0.34, 0.09, ground_y + 1.00, ground_y + 1.12, 0.10, Color(0.66, 0.62, 0.52))
    _box_wall(job, fp1, fu, fn2, door_s, door_w + 0.55, 0.0, 0.58, ground_y, ground_y + 0.13, Color(0.50, 0.46, 0.40))

    if is_shop:
        _add_shopfront(job, fp1, fu, fn2, shop_center, shop_width, h, accent, rng, level)

    # Réservoir d'eau / blocs de climatisation sur le toit des emprises convexes.
    if level >= 2 and _is_convex(pts):
        var roof_y: float = top + (0.80 if tin_roof else 0.02)
        if rng.randf() < 0.34:
            var tank_col: Color = Color(0.10, 0.10, 0.11) if rng.randf() < 0.6 else Color(0.14, 0.32, 0.62)
            _box_wall(job, centroid, Vector2.RIGHT, Vector2.DOWN, 0.0, 1.15, -0.58, 0.58,
                    roof_y, roof_y + 1.05, tank_col)
        elif kind == KIND_FLATS or kind == KIND_SHOP:
            _box_wall(job, centroid, Vector2.RIGHT, Vector2.DOWN, -0.8, 0.95, -0.35, 0.35,
                    roof_y, roof_y + 0.62, Color(0.56, 0.58, 0.58))
            _box_wall(job, centroid, Vector2.RIGHT, Vector2.DOWN, 0.8, 0.95, -0.35, 0.35,
                    roof_y, roof_y + 0.62, Color(0.52, 0.54, 0.54))


## Volume effilé (minaret) : base large, sommet plus étroit, axes u / n2.
func _tapered_box(job: TileJob, center: Vector2, u: Vector2, n2: Vector2,
        base_half: Vector2, top_half: Vector2, y0: float, y1: float, col: Color) -> void:
    var signs: Array[Vector2] = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
    var bottom: Array[Vector3] = []
    var top_pts: Array[Vector3] = []
    for sg in signs:
        var bp: Vector2 = center + u * (sg.x * base_half.x) + n2 * (sg.y * base_half.y)
        var tp: Vector2 = center + u * (sg.x * top_half.x) + n2 * (sg.y * top_half.y)
        bottom.append(Vector3(bp.x, y0, bp.y))
        top_pts.append(Vector3(tp.x, y1, tp.y))
    for i in range(4):
        var j: int = (i + 1) % 4
        # normale sortante approchée de la face
        var mid: Vector2 = (Vector2(bottom[i].x, bottom[i].z) + Vector2(bottom[j].x, bottom[j].z)) * 0.5
        var out2: Vector2 = (mid - center).normalized()
        _quad3(job, bottom[i], bottom[j], top_pts[j], top_pts[i],
                Vector3(out2.x, 0.25, out2.y).normalized(), col.darkened(0.05 * float(i % 2)))
    _quad3(job, top_pts[0], top_pts[1], top_pts[2], top_pts[3], Vector3.UP, col.lightened(0.08))


## Dôme bas approché par anneaux (toit de la mosquée).
func _dome(job: TileJob, center: Vector2, radius: float, y_base: float, col: Color) -> void:
    var segments: int = 14
    var rings: int = 4
    var prev: Array[Vector3] = []
    for r in range(rings + 1):
        var t: float = float(r) / float(rings)
        var ang: float = t * PI * 0.5
        var rr: float = radius * cos(ang)
        var y: float = y_base + radius * 0.62 * sin(ang)
        var ring: Array[Vector3] = []
        for i in range(segments):
            var a: float = TAU * float(i) / float(segments)
            ring.append(Vector3(center.x + cos(a) * rr, y, center.y + sin(a) * rr))
        if r > 0:
            for i in range(segments):
                var j: int = (i + 1) % segments
                var out2 := Vector2(cos(TAU * float(i) / float(segments)), sin(TAU * float(i) / float(segments)))
                _quad3(job, prev[i], prev[j], ring[j], ring[i],
                        Vector3(out2.x, 0.7, out2.y).normalized(), col)
        prev = ring


## Fenêtre en arc étroite, typique de l'architecture soudano-sahélienne.
func _arched_window(job: TileJob, p1: Vector2, u: Vector2, n2: Vector2, s: float,
        y0: float, width: float, height: float, frame_col: Color) -> void:
    _wall_quad(job, p1, u, n2, s, width + 0.22, y0 - 0.08, y0 + height + 0.10, 0.04, frame_col)
    _wall_quad(job, p1, u, n2, s, width, y0, y0 + height - width * 0.5, 0.06, Color(0.07, 0.09, 0.10))
    _wall_quad(job, p1, u, n2, s, width * 0.72, y0 + height - width * 0.5, y0 + height - width * 0.18, 0.06, Color(0.07, 0.09, 0.10))
    _wall_quad(job, p1, u, n2, s, width * 0.38, y0 + height - width * 0.18, y0 + height, 0.06, Color(0.07, 0.09, 0.10))


## Grande Mosquée de Zinder : banco massif, poutres toron, merlons, fenêtres en
## arc, minarets effilés aux angles et dômes bas, dans le style soudano-sahélien.
func _add_mosque_details(job: TileJob, pts: PackedVector2Array, h: float, col: Color, style: Dictionary) -> void:
    var centroid: Vector2 = style["centroid"]
    var accent: Color = style["accent"]
    var top: float = ground_y + h
    var n: int = pts.size()
    var wood := Color(0.30, 0.19, 0.11)
    var front: int = _front_edge(pts, centroid)

    for i in range(n):
        var p1: Vector2 = pts[i]
        var p2: Vector2 = pts[(i + 1) % n]
        var d: Vector2 = p2 - p1
        var edge_len: float = d.length()
        if edge_len < 2.0:
            continue
        var u: Vector2 = d / edge_len
        var n2 := Vector2(u.y, -u.x)
        # Rangées de poutres toron saillantes.
        for beam_y in [ground_y + 3.0, ground_y + 5.6, top - 0.7]:
            var beam_s: float = 1.4
            while beam_s < edge_len - 1.0:
                _box_wall(job, p1, u, n2, beam_s, 0.18, 0.0, 0.75, beam_y, beam_y + 0.20, wood)
                beam_s += 2.3
        # Fenêtres en arc réparties sur chaque façade.
        var count: int = maxi(int(edge_len / 6.5), 1)
        for w_i in range(count):
            var s: float = edge_len * (float(w_i) + 0.5) / float(count)
            if i == front and absf(s - edge_len * 0.5) < 3.4:
                continue   # place de la grande porte
            _arched_window(job, p1, u, n2, s, ground_y + 2.1, 0.85, 3.1, col.lightened(0.16))
            _arched_window(job, p1, u, n2, s, ground_y + 6.0, 0.62, 1.5, col.lightened(0.16))
        # Muret de toit + merlons.
        _wall_quad(job, p1, u, n2, edge_len * 0.5, edge_len, top, top + 0.45, 0.03, col.lightened(0.06))
        var merlon_s: float = 1.0
        while merlon_s < edge_len - 0.6:
            _box_wall(job, p1, u, n2, merlon_s, 0.55, -0.10, 0.16, top + 0.45, top + 1.05, col.lightened(0.10))
            merlon_s += 2.0

    # Grande porte en arc, double battant vert sombre.
    var fp1: Vector2 = pts[front]
    var fp2: Vector2 = pts[(front + 1) % n]
    var front_len: float = fp1.distance_to(fp2)
    var fu: Vector2 = (fp2 - fp1) / maxf(front_len, 0.001)
    var fn2 := Vector2(fu.y, -fu.x)
    var door_s: float = front_len * 0.5
    _wall_quad(job, fp1, fu, fn2, door_s, 3.5, ground_y, ground_y + 4.6, 0.045, col.lightened(0.18))
    _wall_quad(job, fp1, fu, fn2, door_s, 2.9, ground_y, ground_y + 3.9, 0.07, accent.darkened(0.25))
    _wall_quad(job, fp1, fu, fn2, door_s, 2.1, ground_y + 3.9, ground_y + 4.35, 0.07, accent.darkened(0.25))
    _wall_quad(job, fp1, fu, fn2, door_s, 0.08, ground_y + 0.1, ground_y + 3.8, 0.10, accent.darkened(0.5))
    _box_wall(job, fp1, fu, fn2, door_s, 4.2, 0.0, 1.1, ground_y, ground_y + 0.16, Color(0.52, 0.44, 0.34))

    # Axes locaux du bâtiment (plus grand côté) pour dômes et minarets.
    var axis_u: Vector2 = fu
    var axis_n: Vector2 = fn2
    # Quatre dômes bas + un dôme central.
    for off in [Vector2(-15, -10), Vector2(15, -10), Vector2(-15, 10), Vector2(15, 10)]:
        var c: Vector2 = centroid + axis_u * off.x + axis_n * off.y
        _dome(job, c, 5.2, top + 0.05, col.lightened(0.05))
    _dome(job, centroid, 7.0, top + 0.05, col.lightened(0.09))

    # Trois minarets effilés aux angles, avec toron, ouvertures et coiffe pyramidale.
    var tower_heights: Array[float] = [16.5, 14.5, 15.5]
    var tower_idx: int = 0
    for corner_i in [0, 1, 3]:
        if corner_i >= n:
            continue
        var corner: Vector2 = pts[corner_i]
        var center: Vector2 = corner + (centroid - corner).normalized() * 2.6
        var tower_top: float = ground_y + tower_heights[tower_idx]
        tower_idx += 1
        _tapered_box(job, center, axis_u, axis_n, Vector2(2.3, 2.3), Vector2(1.45, 1.45),
                ground_y, tower_top, col)
        # Anneaux de toron sur le minaret.
        var ring_y: float = ground_y + 4.0
        while ring_y < tower_top - 1.2:
            var half: float = lerpf(2.3, 1.45, (ring_y - ground_y) / (tower_top - ground_y))
            for side in [axis_n, -axis_n, axis_u, -axis_u]:
                var side_u: Vector2 = Vector2(-side.y, side.x)
                var base: Vector2 = center + side * half - side_u * half
                var beam_s: float = 0.7
                while beam_s < half * 2.0 - 0.4:
                    _box_wall(job, base, side_u, side, beam_s, 0.15, 0.0, 0.62, ring_y, ring_y + 0.17, wood)
                    beam_s += 1.15
            ring_y += 3.4
        # Petites ouvertures en arc vers le haut, sur la face avant.
        _arched_window(job, center - axis_u * 1.6 + axis_n * 1.62, axis_u, axis_n, 1.6,
                tower_top - 3.4, 0.55, 1.5, col.lightened(0.16))
        # Coiffe pyramidale + épi.
        _tapered_box(job, center, axis_u, axis_n, Vector2(1.55, 1.55), Vector2(0.18, 0.18),
                tower_top, tower_top + 2.4, col.darkened(0.10))
        _box_wall(job, center, axis_u, axis_n, 0.0, 0.16, -0.08, 0.08,
                tower_top + 2.4, tower_top + 3.3, accent)


# ------------------------------------------------------------------ routes (thread)

func _build_roads_job(job: TileJob) -> void:
    var buf: PackedByteArray = FileAccess.get_file_as_bytes(_tile_path(Vector3i(job.key.x, job.key.y, KIND_ROADS)))
    if buf.size() < 4:
        return
    var n: int = buf.decode_u32(0)
    var head: int = 4 + 8 * n
    if n <= 0 or buf.size() < head:
        return
    var coords: PackedFloat32Array = buf.slice(head).to_float32_array()
    # la découpe au bord du rond-point ne sert que pour la tuile qui contient le rond-point
    var near_ring: bool = _dist_to_tile(Vector2.ZERO, job.key, road_tile_m) <= clip_radius + 1.0
    var cursor: int = 0
    for i in range(n):
        var cnt: int = buf.decode_u32(4 + 4 * i)
        var cls: int = buf.decode_u32(4 + 4 * n + 4 * i)
        if (cursor + cnt) * 2 > coords.size():
            break
        var pts := PackedVector2Array()
        pts.resize(cnt)
        for j in range(cnt):
            pts[j] = Vector2(coords[(cursor + j) * 2], coords[(cursor + j) * 2 + 1])
        cursor += cnt
        if cnt < 2:
            continue
        var width: float = default_road_width
        if cls < ROAD_WIDTHS.size():
            width = float(ROAD_WIDTHS[cls])
        if near_ring:
            for piece: PackedVector2Array in _clip(pts, _clip_for(width)):
                _add_ribbon(job, piece, width * 0.5)
        else:
            _add_ribbon(job, pts, width * 0.5)
    job.kept = job.verts.size() / 6


func _clip_for(width: float) -> float:
    var hw: float = width * 0.5
    return maxf(sqrt(maxf(clip_radius * clip_radius - hw * hw, 0.0)) - 0.5, 1.0)


## Découpe la polyligne : ne garde que les parties hors du cercle de rayon rc
func _clip(pts: PackedVector2Array, rc: float) -> Array:
    var result: Array = []
    var current := PackedVector2Array()
    for i in range(pts.size() - 1):
        var a: Vector2 = pts[i]
        var b: Vector2 = pts[i + 1]
        var dv: Vector2 = b - a
        var qa: float = dv.dot(dv)
        if qa < 0.0001:
            continue
        var bq: float = 2.0 * a.dot(dv)
        var cq: float = a.dot(a) - rc * rc
        var disc: float = bq * bq - 4.0 * qa * cq
        var intervals: Array = []
        var hit: bool = false
        var t1: float = 0.0
        var t2: float = 0.0
        if disc > 0.0:
            var sq: float = sqrt(disc)
            t1 = (-bq - sq) / (2.0 * qa)
            t2 = (-bq + sq) / (2.0 * qa)
            hit = t2 > 0.0 and t1 < 1.0
        if hit:
            if t1 > 0.0:
                intervals.append(Vector2(0.0, t1))
            if t2 < 1.0:
                intervals.append(Vector2(t2, 1.0))
        else:
            intervals.append(Vector2(0.0, 1.0))
        for iv: Vector2 in intervals:
            var pa: Vector2 = a + dv * iv.x
            var pb: Vector2 = a + dv * iv.y
            if current.is_empty():
                current.append(pa)
            elif current[current.size() - 1].distance_to(pa) > 0.01:
                if current.size() >= 2:
                    result.append(current)
                current = PackedVector2Array()
                current.append(pa)
            current.append(pb)
            if iv.y < 1.0:
                if current.size() >= 2:
                    result.append(current)
                current = PackedVector2Array()
    if current.size() >= 2:
        result.append(current)
    return result


## Ruban le long d'une polyligne (coins en onglet) ; renvoie le nombre de segments
func _add_ribbon(job: TileJob, pts: PackedVector2Array, hw: float) -> int:
    var clean := PackedVector2Array()
    for p: Vector2 in pts:
        if clean.is_empty() or clean[clean.size() - 1].distance_to(p) > 0.05:
            clean.append(p)
    var n: int = clean.size()
    if n < 2:
        return 0
    var left := PackedVector2Array()
    var right := PackedVector2Array()
    for i in range(n):
        var dir_prev: Vector2 = Vector2.ZERO
        var dir_next: Vector2 = Vector2.ZERO
        if i > 0:
            dir_prev = (clean[i] - clean[i - 1]).normalized()
        if i < n - 1:
            dir_next = (clean[i + 1] - clean[i]).normalized()
        var tangent: Vector2 = dir_prev + dir_next
        var seg_dir: Vector2 = dir_next if i < n - 1 else dir_prev
        if tangent.length() < 0.001:
            tangent = seg_dir
        tangent = tangent.normalized()
        var normal: Vector2 = Vector2(-tangent.y, tangent.x)
        var seg_normal: Vector2 = Vector2(-seg_dir.y, seg_dir.x)
        var factor: float = 1.0 / maxf(absf(normal.dot(seg_normal)), 0.5)
        var offset: Vector2 = normal * hw * factor
        left.append(clean[i] - offset)
        right.append(clean[i] + offset)
    for i in range(n - 1):
        _vert(job, left[i])
        _vert(job, left[i + 1])
        _vert(job, right[i + 1])
        _vert(job, left[i])
        _vert(job, right[i + 1])
        _vert(job, right[i])
    return n - 1


func _vert(job: TileJob, p: Vector2) -> void:
    job.verts.append(Vector3(p.x, surface_y, p.y))
    job.normals.append(Vector3.UP)
    job.uvs.append(p / road_uv_m)
