extends Node3D
## Ville vivante : piétons (modèles Rakia, Sani, Issoufou, Luw) qui suivent les vraies
## routes OpenStreetMap des tuiles r_X_Y.bin, autour du joueur.
## Les agents trop loin sont recyclés près du joueur : coût constant.
## Scénario abandonné : ce système remplace missions et dialogues.

const ROAD_WIDTHS: Array = [18.0, 16.0, 14.0, 12.0, 10.0, 8.0, 7.0, 6.0, 5.0, 4.0, 4.0, 2.0, 2.0, 2.0, 2.0]
const PED_MODELS: Array = ["res://Rakia.fbx", "res://Sani.fbx", "res://issoufou.fbx", "res://luw_rigged_mixamo_compatible.fbx"]
const ANIM_DIR: String = "res://assets/animations/new/"
## Animations Mixamo par genre de modèle (Rakia/Luw féminins, Sani/Issoufou masculins)
const ANIM_SETS: Dictionary = {
	"f": {
		"walk": ANIM_DIR + "Walking female.fbx",
		"text_walk": ANIM_DIR + "Texting And Walking female.fbx",
		"idle": ANIM_DIR + "Happy Idle.fbx",
		"talk": ANIM_DIR + "Talking female.fbx",
		"phone": ANIM_DIR + "Talking On Phone female.fbx",
		"look": ANIM_DIR + "Look Around female.fbx",
		"argue": ANIM_DIR + "Standing Arguing female.fbx",
		"sit": ANIM_DIR + "Sitting Idle female.fbx",
		"wave": ANIM_DIR + "Waving one hand.fbx",
	},
	"m": {
		"walk": "res://assets/animations/Walking.fbx",
		"text_walk": "res://assets/animations/Walking.fbx",
		"idle": "res://assets/animations/Idle.fbx",
		"talk": ANIM_DIR + "Talking male.fbx",
		"phone": ANIM_DIR + "Talking On A Cell Phone male.fbx",
		"look": ANIM_DIR + "Looking Around male.fbx",
		"argue": ANIM_DIR + "Talking Phone Pacing male.fbx",
		"sit": ANIM_DIR + "Sitting Idle male.fbx",
		"wave": ANIM_DIR + "Waving two hand.fbx",
	},
}
const MODEL_GENDER: Array = ["f", "m", "m", "f"]  # Rakia, Sani, Issoufou, Luw
const PAUSE_STATES: Array = ["talk", "phone", "look", "idle", "argue", "sit"]

const PED_LAYER: int = 16   # couche physique des piétons
@export var pedestrian_count: int = 10
@export var car_count: int = 6
@export var moto_count: int = 5
@export var spawn_min: float = 45.0
@export var spawn_max: float = 150.0
@export var recycle_radius: float = 200.0

var _player: Node3D
var _rng := RandomNumberGenerator.new()
var _roads: Array = []          # {pts: PackedVector2Array, width: float, cls: int}
var _roads_center := Vector2(1e9, 1e9)
var _agents: Array = []         # dictionnaires d'agents
var _clips: Dictionary = {}  # chemin -> Animation source
var _hips_rest: Dictionary = {}  # Animation source -> rotation au repos de ses hanches
var _check_timer: float = 0.0

func _ready() -> void:
	_rng.randomize()
	_player = get_parent().get_node_or_null("Player") as Node3D
	for gender in ANIM_SETS.keys():
		for state in ANIM_SETS[gender].keys():
			var path: String = ANIM_SETS[gender][state]
			if not _clips.has(path):
				_clips[path] = _load_clip(path)
	_refresh_roads(true)
	for i in range(pedestrian_count):
		_spawn_pedestrian(i)
	print("Ville vivante : ", _agents.size(), " agents, ", _roads.size(), " routes chargées")

# ------------------------------------------------------------------ routes
func _refresh_roads(force: bool = false) -> void:
	if _player == null:
		return
	var p := Vector2(_player.global_position.x, _player.global_position.z)
	if not force and p.distance_to(_roads_center) < 200.0:
		return
	_roads_center = p
	_roads.clear()
	var cx: int = int(floor(p.x / 400.0))
	var cy: int = int(floor(p.y / 400.0))
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			_load_road_tile(cx + dx, cy + dy)

func _load_road_tile(tx: int, ty: int) -> void:
	var path: String = "res://assets/data/tiles/r_%d_%d.bin" % [tx, ty]
	var buf: PackedByteArray = FileAccess.get_file_as_bytes(path)
	if buf.size() < 4:
		return
	var n: int = buf.decode_u32(0)
	var head: int = 4 + 8 * n
	if n <= 0 or buf.size() < head:
		return
	var coords: PackedFloat32Array = buf.slice(head).to_float32_array()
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
		var width: float = 6.0
		if cls < ROAD_WIDTHS.size():
			width = float(ROAD_WIDTHS[cls])
		_roads.append({"pts": pts, "width": width, "cls": cls})

## Route au hasard dont un point est à distance utile du joueur.
## min_width : les véhicules évitent ruelles et sentiers.
func _pick_road(min_width: float) -> Dictionary:
	if _player == null or _roads.is_empty():
		return {}
	var p := Vector2(_player.global_position.x, _player.global_position.z)
	var best: Dictionary = {}
	var best_score: float = 1e9
	for attempt in range(60):
		var road: Dictionary = _roads[_rng.randi() % _roads.size()]
		if float(road.width) < min_width:
			continue
		var pts: PackedVector2Array = road.pts
		var mid: Vector2 = pts[pts.size() / 2]
		var d: float = mid.distance_to(p)
		if d < spawn_min * 0.5 or d > spawn_max * 1.6:
			continue
		var score: float = absf(d - 90.0) + _rng.randf() * 30.0
		if score < best_score:
			best_score = score
			best = road
	return best

# ------------------------------------------------------------------ agents
func _new_agent(node: Node3D, kind: String, speed: float, lane: float) -> Dictionary:
	var agent: Dictionary = {
		"node": node, "kind": kind, "speed": speed, "lane": lane,
		"pts": PackedVector2Array(), "width": 6.0, "index": 0, "dir": 1,
		"pos": Vector2.ZERO, "heading": 0.0, "pause": 0.0, "wheels": [],
		"anim": null, "state": "",
	}
	_agents.append(agent)
	_place_on_road(agent, true)
	return agent

func _place_on_road(agent: Dictionary, first: bool = false) -> void:
	var min_width: float = 3.5 if agent.kind == "ped" else (5.0 if agent.kind == "moto" else 6.0)
	var node: Node3D = agent.node
	var pp := Vector2.ZERO
	if _player != null:
		pp = Vector2(_player.global_position.x, _player.global_position.z)
	# un agent replacé repart de zéro : plus de tabouret ni de pause
	agent.pause = 0.0
	agent.blocked = 0.0
	agent.stopped = false
	if agent.has("stool"):
		(agent.stool as Node3D).visible = false
	# au lancement on accepte plus près, ensuite jamais à moins de spawn_min
	var min_d: float = 12.0 if first else spawn_min
	for attempt in range(8):
		var road: Dictionary = _pick_road(min_width)
		if road.is_empty():
			break
		var pts: PackedVector2Array = road.pts
		var dir: int = 1 if _rng.randf() < 0.5 else -1
		var index: int = _rng.randi_range(0, pts.size() - 2)
		var a: Vector2 = pts[index]
		var b: Vector2 = pts[index + 1]
		var seg_dir: Vector2 = (b - a).normalized() * float(dir)
		var right := Vector2(-seg_dir.y, seg_dir.x)
		var pos: Vector2 = a.lerp(b, _rng.randf()) + right * _lane_offset(agent, float(road.width))
		var d: float = pos.distance_to(pp)
		if d < min_d or d > recycle_radius * 0.9:
			continue
		agent.pts = pts
		agent.width = float(road.width)
		agent.dir = dir
		agent.index = index
		agent.pos = pos
		node.visible = true
		node.global_position = Vector3(pos.x, 0.0, pos.y)
		_set_solid(agent, true)
		return
	# aucune place valable : on cache l'agent et on réessaie dans une seconde
	agent.pts = PackedVector2Array()
	agent.retry = 1.0
	node.visible = false
	_set_solid(agent, false)

## Décalage latéral : les piétons restent sur le bord de la route.
func _lane_offset(agent: Dictionary, width: float) -> float:
	var lane: float = float(agent.lane)
	if agent.kind == "ped":
		return maxf(width * 0.5 - 0.7, 0.8) * (1.0 if lane >= 0.0 else -1.0)
	return lane

func _set_solid(agent: Dictionary, solid: bool) -> void:
	if agent.has("body"):
		(agent.body as CollisionObject3D).collision_layer = PED_LAYER if solid else 0

func _process(delta: float) -> void:
	if _player == null:
		return
	_check_timer += delta
	if _check_timer > 2.0:
		_check_timer = 0.0
		_refresh_roads()
	var pp := Vector2(_player.global_position.x, _player.global_position.z)
	for agent in _agents:
		_step_agent(agent, delta, pp)

func _step_agent(agent: Dictionary, delta: float, pp: Vector2) -> void:
	var node: Node3D = agent.node
	var pts: PackedVector2Array = agent.pts
	if pts.size() < 2:
		agent.retry = float(agent.get("retry", 0.0)) - delta
		if float(agent.retry) <= 0.0:
			_place_on_road(agent)
		return
	if (agent.pos as Vector2).distance_to(pp) > recycle_radius:
		_place_on_road(agent)
		pts = agent.pts
		if pts.size() < 2:
			return
	# 7 : s'écarter d'un véhicule qui arrive (prioritaire sur tout le reste)
	if agent.kind == "ped" and _dodge_vehicles(agent, delta):
		return
	# pause occasionnelle des piétons (discuter, regarder une boutique)
	if agent.kind == "ped":
		if float(agent.pause) > 0.0:
			agent.pause = float(agent.pause) - delta
			if float(agent.pause) <= 0.0 and agent.has("stool"):
				(agent.stool as Node3D).visible = false
			return
		if _rng.randf() < delta * 0.025:
			agent.pause = _rng.randf_range(4.0, 10.0)
			var state: String = PAUSE_STATES[_rng.randi() % PAUSE_STATES.size()]
			if pp.distance_to(agent.pos) < 14.0 and _rng.randf() < 0.4:
				state = "wave"
			if state == "sit" and agent.has("stool"):
				(agent.stool as Node3D).visible = true
			_set_ped_anim(agent, state)
			return
	# cible : prochain point de la route, décalé sur sa voie
	var target_index: int = int(agent.index) + (1 if int(agent.dir) == 1 else 0)
	target_index = clampi(target_index, 0, pts.size() - 1)
	var a: Vector2 = pts[int(agent.index)]
	var b: Vector2 = pts[int(agent.index) + 1]
	var seg: Vector2 = (b - a)
	if seg.length() < 0.01:
		_advance(agent)
		return
	var seg_dir: Vector2 = seg.normalized() * float(agent.dir)
	var right: Vector2 = Vector2(-seg_dir.y, seg_dir.x)
	var target: Vector2 = pts[target_index] + right * _lane_offset(agent, float(agent.width))
	var to_target: Vector2 = target - (agent.pos as Vector2)
	var dist: float = to_target.length()
	# ralentir si le joueur est juste devant
	var speed: float = float(agent.speed)
	var to_player: Vector2 = pp - (agent.pos as Vector2)
	if to_player.length() < 7.0 and to_player.normalized().dot(seg_dir) > 0.6:
		speed *= clampf((to_player.length() - 2.5) / 4.5, 0.0, 1.0)
	if agent.kind == "ped":
		# ne pas pousser le joueur
		if to_player.length() < 0.9 and to_player.dot(to_target) > 0.0:
			speed = 0.0
		# deux seuils pour éviter de clignoter entre marche et arrêt
		var stopped: bool = bool(agent.get("stopped", false))
		stopped = speed < (0.45 if stopped else 0.25)
		agent.stopped = stopped
		if stopped:
			speed = 0.0
			_set_ped_anim(agent, "idle")
		else:
			_set_ped_anim(agent, String(agent.get("walk_state", "walk")))
	if dist < 0.6:
		_advance(agent)
	else:
		agent.pos = (agent.pos as Vector2) + to_target.normalized() * minf(speed * delta, dist)
		var wanted: float = atan2(to_target.x, to_target.y) if agent.kind == "ped" else atan2(-to_target.x, -to_target.y)
		agent.heading = lerp_angle(float(agent.heading), wanted, clampf(delta * 3.0, 0.0, 1.0))
	node.global_position = Vector3((agent.pos as Vector2).x, 0.0, (agent.pos as Vector2).y)
	node.rotation.y = float(agent.heading)
	for wheel in agent.wheels:
		(wheel as Node3D).rotate_x(speed * delta / 0.32)

## Écarte le piéton des véhicules. Renvoie true s'il est en train d'esquiver.
func _dodge_vehicles(agent: Dictionary, delta: float) -> bool:
	var node: Node3D = agent.node
	var pos: Vector2 = agent.pos
	var push := Vector2.ZERO
	var inside: bool = false
	for item in get_tree().get_nodes_in_group("vehicle"):
		var car := item as Node3D
		if car == null:
			continue
		var car_pos := Vector2(car.global_position.x, car.global_position.z)
		if pos.distance_to(car_pos) > 14.0:
			continue
		var vel := Vector2.ZERO
		if car is RigidBody3D:
			var v: Vector3 = (car as RigidBody3D).linear_velocity
			vel = Vector2(v.x, v.z)
		var rel: Vector2 = pos - car_pos
		# voiture qui roule vers le piéton : pas de côté
		if vel.length() > 1.5:
			var ahead: float = rel.dot(vel.normalized())
			var side: float = rel.dot(Vector2(-vel.y, vel.x).normalized())
			if ahead > 0.0 and ahead < 3.0 + vel.length() * 1.2 and absf(side) < 2.2:
				push = Vector2(-vel.y, vel.x).normalized() * (1.0 if side >= 0.0 else -1.0) * 3.5 * delta
		# jamais à l'intérieur de la carrosserie (garée ou non)
		var center: Vector3 = car.get("body_center") if car.get("body_center") != null else Vector3(0, 0.8, 0)
		var half: Vector3 = car.get("body_half") if car.get("body_half") != null else Vector3(1.0, 0.7, 2.3)
		var local: Vector3 = car.to_local(Vector3(pos.x, car.global_position.y, pos.y))
		var dx: float = local.x - center.x
		var dz: float = local.z - center.z
		var ox: float = half.x + 0.35 - absf(dx)
		var oz: float = half.z + 0.35 - absf(dz)
		if ox > 0.0 and oz > 0.0:
			if ox < oz:
				local.x += ox * (1.0 if dx >= 0.0 else -1.0)
			else:
				local.z += oz * (1.0 if dz >= 0.0 else -1.0)
			var out: Vector3 = car.to_global(local)
			pos = Vector2(out.x, out.z)
			inside = true
	if push == Vector2.ZERO and not inside:
		agent.blocked = 0.0
		return false
	pos += push
	agent.pos = pos
	node.global_position = Vector3(pos.x, 0.0, pos.y)
	if push != Vector2.ZERO:
		agent.pause = 0.0
		if agent.has("stool"):
			(agent.stool as Node3D).visible = false
		_set_ped_anim(agent, String(agent.get("walk_state", "walk")))
		return true
	# bloqué contre une voiture à l'arrêt : demi-tour après 2 secondes
	agent.blocked = float(agent.get("blocked", 0.0)) + delta
	if float(agent.blocked) > 2.0:
		agent.blocked = 0.0
		agent.dir = -int(agent.dir)
	return false

func _advance(agent: Dictionary) -> void:
	var pts: PackedVector2Array = agent.pts
	agent.index = int(agent.index) + int(agent.dir)
	if int(agent.index) < 0 or int(agent.index) > pts.size() - 2:
		# bout de route : chercher une route qui continue, sinon demi-tour
		var end: Vector2 = pts[0] if int(agent.dir) == -1 else pts[pts.size() - 1]
		var next_road: Dictionary = _connected_road(end, agent)
		if next_road.is_empty():
			agent.dir = -int(agent.dir)
			agent.index = clampi(int(agent.index), 0, pts.size() - 2)
		else:
			agent.pts = next_road.pts
			agent.width = float(next_road.width)
			var np: PackedVector2Array = next_road.pts
			if np[0].distance_to(end) <= np[np.size() - 1].distance_to(end):
				agent.dir = 1
				agent.index = 0
			else:
				agent.dir = -1
				agent.index = np.size() - 2

func _connected_road(end: Vector2, agent: Dictionary) -> Dictionary:
	var min_width: float = 3.5 if agent.kind == "ped" else (5.0 if agent.kind == "moto" else 6.0)
	var candidates: Array = []
	for road in _roads:
		if float(road.width) < min_width or road.pts == agent.pts:
			continue
		var pts: PackedVector2Array = road.pts
		if pts[0].distance_to(end) < 12.0 or pts[pts.size() - 1].distance_to(end) < 12.0:
			candidates.append(road)
	if candidates.is_empty():
		return {}
	return candidates[_rng.randi() % candidates.size()]

# ------------------------------------------------------------------ piétons
func _spawn_pedestrian(i: int) -> void:
	var path: String = PED_MODELS[i % PED_MODELS.size()]
	var packed: PackedScene = load(path)
	if packed == null:
		push_error("Ville vivante : modèle introuvable " + path)
		return
	var node := Node3D.new()
	node.name = "Pieton_%d" % i
	var model: Node3D = packed.instantiate()
	var scale_v: float = _rng.randf_range(0.94, 1.04)
	model.scale = Vector3.ONE * scale_v
	node.add_child(model)
	add_child(node)
	# corps solide : le joueur ne traverse plus les piétons
	var body := AnimatableBody3D.new()
	body.sync_to_physics = false
	body.collision_layer = PED_LAYER
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.3
	capsule.height = 1.7
	shape.shape = capsule
	shape.position = Vector3(0, 0.85, 0)
	body.add_child(shape)
	node.add_child(body)
	var skeleton: Skeleton3D = _find_skeleton(model)
	if skeleton != null:
		var player := AnimationPlayer.new()
		node.add_child(player)
		player.root_node = NodePath("..")
		var gender: String = MODEL_GENDER[i % MODEL_GENDER.size()]
		var library := AnimationLibrary.new()
		for state in ANIM_SETS[gender].keys():
			var clip: Animation = _clips.get(ANIM_SETS[gender][state])
			if clip != null:
				library.add_animation(StringName(state), _retarget(clip, node, skeleton))
		player.add_animation_library(&"", library)
		# tabouret pour l'animation assise, caché sauf pendant la pause assise
		var stool := Node3D.new()
		_box(stool, Vector3(0.42, 0.06, 0.42), Vector3(0, 0.45, 0.05), _mat(Color(0.45, 0.28, 0.14), 0.85))
		for sx in [-0.17, 0.17]:
			for sz in [-0.12, 0.22]:
				_box(stool, Vector3(0.05, 0.45, 0.05), Vector3(sx, 0.22, sz), _mat(Color(0.35, 0.20, 0.10), 0.9))
		stool.visible = false
		node.add_child(stool)
		var agent: Dictionary = _new_agent(node, "ped", _rng.randf_range(1.1, 1.7), 1.0 if _rng.randf() < 0.5 else -1.0)
		agent.anim = player
		agent.stool = stool
		agent.model = model
		agent.body = body
		_set_solid(agent, (agent.pts as PackedVector2Array).size() >= 2)
		agent.walk_state = "text_walk" if gender == "f" and _rng.randf() < 0.35 else "walk"
		_set_ped_anim(agent, String(agent.walk_state))
	else:
		var bare: Dictionary = _new_agent(node, "ped", 1.3, 1.0)
		bare.body = body
		_set_solid(bare, (bare.pts as PackedVector2Array).size() >= 2)

func _set_ped_anim(agent: Dictionary, state: String) -> void:
	if agent.anim == null or String(agent.state) == state:
		return
	agent.state = state
	# les clips n'ont plus de déplacement des hanches : on descend le modèle pour l'asseoir
	if agent.has("model"):
		(agent.model as Node3D).position.y = -0.4 if state == "sit" else 0.0
	var player: AnimationPlayer = agent.anim
	if player.has_animation(state):
		player.play(state, 0.25)
		player.speed_scale = float(agent.speed) / 1.4 if state in ["walk", "text_walk"] else 1.0

func _load_clip(path: String) -> Animation:
	var packed: PackedScene = load(path)
	if packed == null:
		return null
	var root_node: Node = packed.instantiate()
	var player: AnimationPlayer = _find_anim_player(root_node)
	var clip: Animation = null
	if player != null:
		for candidate in player.get_animation_list():
			if String(candidate) == "RESET":
				continue
			clip = player.get_animation(candidate)
			if clip != null and clip.get_track_count() > 0:
				break
	var source_skeleton: Skeleton3D = _find_skeleton(root_node)
	if clip != null and source_skeleton != null:
		_hips_rest[clip] = source_skeleton.get_bone_rest(0).basis.get_rotation_quaternion()
	root_node.queue_free()
	return clip

## Recopie le clip Mixamo sur le squelette du modèle (mêmes noms d'os),
## sans déplacement racine : l'agent avance par le code.
func _retarget(source: Animation, root_node: Node3D, skeleton: Skeleton3D) -> Animation:
	var anim: Animation = source.duplicate(true)
	anim.loop_mode = Animation.LOOP_LINEAR
	var skel_path: String = String(root_node.get_path_to(skeleton))
	for t in range(anim.get_track_count() - 1, -1, -1):
		var type: int = anim.track_get_type(t)
		var path: NodePath = anim.track_get_path(t)
		if path.get_subname_count() != 1 or type == Animation.TYPE_POSITION_3D:
			anim.remove_track(t)
			continue
		var bone: String = String(path.get_subname(0))
		if skeleton.find_bone(bone) < 0:
			# essayer sans préfixe mixamorig_ / avec
			var alt: String = _bone_key(bone)
			var found: String = ""
			for i in range(skeleton.get_bone_count()):
				var name_i: String = skeleton.get_bone_name(i)
				if _bone_key(name_i) == alt:
					found = name_i
					break
			if found.is_empty():
				anim.remove_track(t)
				continue
			bone = found
		anim.track_set_path(t, NodePath(skel_path + ":" + bone))
		# Walking.fbx et Idle.fbx ont des hanches tournées de 90° : sans
		# correction, le personnage marche couché.
		var idx: int = skeleton.find_bone(bone)
		if type == Animation.TYPE_ROTATION_3D and skeleton.get_bone_parent(idx) < 0 and _hips_rest.has(source):
			var fix: Quaternion = skeleton.get_bone_rest(idx).basis.get_rotation_quaternion() * (_hips_rest[source] as Quaternion).inverse()
			for k in range(anim.track_get_key_count(t)):
				anim.track_set_key_value(t, k, fix * (anim.track_get_key_value(t, k) as Quaternion))
	return anim

## Nom d'os sans préfixe Mixamo : mixamorig_, mixamorig: ou numéroté (mixamorig9_).
func _bone_key(bone: String) -> String:
	return RegEx.create_from_string("^mixamorig[0-9]*[_:]").sub(bone, "")

func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child in node.get_children():
		var found: Skeleton3D = _find_skeleton(child)
		if found != null:
			return found
	return null

func _find_anim_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for child in node.get_children():
		var found: AnimationPlayer = _find_anim_player(child)
		if found != null:
			return found
	return null

# ------------------------------------------------------------------ véhicules
const CAR_COLORS: Array = [
	Color(0.85, 0.85, 0.87), Color(0.15, 0.15, 0.17), Color(0.65, 0.12, 0.10),
	Color(0.10, 0.25, 0.55), Color(0.80, 0.55, 0.10), Color(0.20, 0.45, 0.25),
	Color(0.55, 0.55, 0.58), Color(0.45, 0.20, 0.08),
]

func _mat(color: Color, roughness: float = 0.6, metallic: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	return m

func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _wheel(parent: Node3D, pos: Vector3, radius: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = 0.22
	mesh.radial_segments = 12
	mi.mesh = mesh
	mi.rotation.z = PI * 0.5
	mi.position = pos
	mi.material_override = _mat(Color(0.05, 0.05, 0.06), 0.9)
	var hub := MeshInstance3D.new()
	var hub_mesh := CylinderMesh.new()
	hub_mesh.top_radius = radius * 0.45
	hub_mesh.bottom_radius = radius * 0.45
	hub_mesh.height = 0.24
	hub_mesh.radial_segments = 8
	hub.mesh = hub_mesh
	hub.material_override = _mat(Color(0.7, 0.7, 0.72), 0.4, 0.6)
	mi.add_child(hub)
	parent.add_child(mi)
	return mi

func _spawn_vehicle(i: int, moto: bool) -> void:
	var node := Node3D.new()
	node.name = ("Moto_%d" if moto else "Voiture_%d") % i
	add_child(node)
	var wheels: Array = []
	if moto:
		var color: Color = CAR_COLORS[_rng.randi() % CAR_COLORS.size()]
		_box(node, Vector3(0.28, 0.35, 1.5), Vector3(0, 0.55, 0), _mat(color, 0.4, 0.3))
		_box(node, Vector3(0.34, 0.12, 0.7), Vector3(0, 0.82, 0.25), _mat(Color(0.08, 0.08, 0.09), 0.8))
		_box(node, Vector3(0.55, 0.06, 0.08), Vector3(0, 1.0, -0.65), _mat(Color(0.2, 0.2, 0.22), 0.5, 0.5))
		_box(node, Vector3(0.22, 0.22, 0.1), Vector3(0, 0.85, -0.78), _mat(Color(1.0, 0.95, 0.75), 0.3))
		# conducteur casqué, silhouette simple
		_box(node, Vector3(0.42, 0.62, 0.3), Vector3(0, 1.25, 0.15), _mat(CAR_COLORS[_rng.randi() % CAR_COLORS.size()], 0.8))
		var helmet := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.17
		sphere.height = 0.34
		sphere.radial_segments = 10
		sphere.rings = 6
		helmet.mesh = sphere
		helmet.position = Vector3(0, 1.72, 0.1)
		helmet.material_override = _mat(color, 0.35, 0.2)
		node.add_child(helmet)
		wheels.append(_wheel(node, Vector3(0, 0.32, -0.72), 0.32))
		wheels.append(_wheel(node, Vector3(0, 0.32, 0.72), 0.32))
		var agent: Dictionary = _new_agent(node, "moto", _rng.randf_range(7.0, 11.0), 2.4)
		agent.wheels = wheels
	else:
		var taxi: bool = i % 3 == 0
		var color: Color = Color(0.92, 0.92, 0.90) if taxi else CAR_COLORS[_rng.randi() % CAR_COLORS.size()]
		var body_mat: Material = _mat(color, 0.35, 0.4)
		_box(node, Vector3(1.78, 0.55, 4.3), Vector3(0, 0.55, 0), body_mat)
		_box(node, Vector3(1.82, 0.22, 4.34), Vector3(0, 0.32, 0), _mat(Color(0.12, 0.12, 0.13), 0.7))
		if taxi:
			_box(node, Vector3(1.80, 0.30, 4.32), Vector3(0, 0.62, 0), _mat(Color(0.95, 0.45, 0.05), 0.4, 0.2))
		_box(node, Vector3(1.6, 0.52, 2.1), Vector3(0, 1.08, 0.15), _mat(Color(0.08, 0.10, 0.14), 0.15, 0.6))
		_box(node, Vector3(1.66, 0.08, 2.2), Vector3(0, 1.37, 0.15), body_mat)
		if taxi:
			_box(node, Vector3(0.7, 0.18, 0.3), Vector3(0, 1.52, 0.15), _mat(Color(0.98, 0.75, 0.10), 0.4))
		_box(node, Vector3(0.42, 0.16, 0.06), Vector3(-0.6, 0.62, -2.16), _mat(Color(1.0, 0.96, 0.80), 0.25))
		_box(node, Vector3(0.42, 0.16, 0.06), Vector3(0.6, 0.62, -2.16), _mat(Color(1.0, 0.96, 0.80), 0.25))
		_box(node, Vector3(0.42, 0.14, 0.06), Vector3(-0.6, 0.62, 2.16), _mat(Color(0.75, 0.08, 0.06), 0.3))
		_box(node, Vector3(0.42, 0.14, 0.06), Vector3(0.6, 0.62, 2.16), _mat(Color(0.75, 0.08, 0.06), 0.3))
		for wx in [-0.82, 0.82]:
			for wz in [-1.45, 1.45]:
				wheels.append(_wheel(node, Vector3(wx, 0.34, wz), 0.34))
		var agent: Dictionary = _new_agent(node, "car", _rng.randf_range(6.0, 10.0), 1.9)
		agent.wheels = wheels
