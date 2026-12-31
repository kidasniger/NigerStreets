extends Node
# Gestionnaire de missions : charge assets/data/story/missions/<id>.json, suit les objectifs,
# affiche l'objectif en haut au centre, applique les effets de fin de mission.
#
# Utilisation : MissionManager.start_mission("m01") puis MissionManager.complete_objective("parler_sani")

signal mission_started(mission_id: String)
signal objective_completed(mission_id: String, objective_id: String)
signal mission_completed(mission_id: String)

const MISSIONS_DIR: String = "res://assets/data/story/missions/"
const GOLD: Color = Color(1.0, 0.72, 0.20)

var mission: Dictionary = {}
var done_objectives: Array = []
var _box: VBoxContainer
var _title: Label
var _objective: Label

func _ready() -> void:
    process_mode = Node.PROCESS_MODE_ALWAYS
    _build_ui()
    var saved: String = StoryState.current_mission
    if saved != "" and _load_mission(saved):
        done_objectives = StoryState.mission_progress.duplicate()
    _refresh_ui()

func is_active(mission_id: String = "") -> bool:
    if mission.is_empty():
        return false
    return mission_id == "" or str(mission.get("id", "")) == mission_id

func start_mission(mission_id: String) -> void:
    if not _load_mission(mission_id):
        return
    done_objectives = []
    StoryState.current_mission = mission_id
    StoryState.mission_progress = []
    StoryState.chapter = int(mission.get("chapter", StoryState.chapter))
    StoryState.apply_effects(mission.get("on_start", {}))
    StoryState.save_game()
    _refresh_ui()
    mission_started.emit(mission_id)

func complete_objective(objective_id: String) -> void:
    if mission.is_empty() or done_objectives.has(objective_id):
        return
    if not _has_objective(objective_id):
        push_warning("MissionManager : objectif inconnu : " + objective_id)
        return
    done_objectives.append(objective_id)
    StoryState.mission_progress = done_objectives.duplicate()
    objective_completed.emit(str(mission.get("id", "")), objective_id)
    if _remaining_required() == 0:
        complete_mission()
    else:
        StoryState.save_game()
        _refresh_ui()

func complete_mission() -> void:
    if mission.is_empty():
        return
    var mission_id: String = str(mission.get("id", ""))
    var on_complete: Dictionary = mission.get("on_complete", {})
    var next_id: String = str(on_complete.get("next", ""))
    StoryState.apply_effects(on_complete)
    if not StoryState.completed_missions.has(mission_id):
        StoryState.completed_missions.append(mission_id)
    StoryState.current_mission = ""
    StoryState.mission_progress = []
    mission = {}
    done_objectives = []
    StoryState.save_game()
    _refresh_ui()
    mission_completed.emit(mission_id)
    if next_id != "":
        start_mission(next_id)

func current_objective_text() -> String:
    for o in mission.get("objectives", []):
        var od: Dictionary = o
        if not done_objectives.has(str(od.get("id", ""))):
            return str(od.get("text", ""))
    return ""

func _has_objective(objective_id: String) -> bool:
    for o in mission.get("objectives", []):
        var od: Dictionary = o
        if str(od.get("id", "")) == objective_id:
            return true
    return false

func _remaining_required() -> int:
    var n: int = 0
    for o in mission.get("objectives", []):
        var od: Dictionary = o
        if bool(od.get("optional", false)):
            continue
        if not done_objectives.has(str(od.get("id", ""))):
            n += 1
    return n

func _load_mission(mission_id: String) -> bool:
    var path: String = MISSIONS_DIR + mission_id + ".json"
    if not FileAccess.file_exists(path):
        push_error("MissionManager : mission introuvable : " + path)
        return false
    var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
    if not (data is Dictionary):
        push_error("MissionManager : JSON illisible : " + path)
        return false
    mission = data as Dictionary
    return true

func _build_ui() -> void:
    var layer: CanvasLayer = CanvasLayer.new()
    layer.layer = 6
    add_child(layer)
    _box = VBoxContainer.new()
    _box.set_anchors_preset(Control.PRESET_CENTER_TOP)
    _box.grow_horizontal = Control.GROW_DIRECTION_BOTH
    _box.offset_top = 12.0
    _box.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _box.visible = false
    layer.add_child(_box)
    _title = _make_label(18, GOLD)
    _objective = _make_label(22, Color.WHITE)
    _box.add_child(_title)
    _box.add_child(_objective)

func _make_label(font_size: int, color: Color) -> Label:
    var label: Label = Label.new()
    label.add_theme_font_size_override("font_size", font_size)
    label.add_theme_color_override("font_color", color)
    label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
    label.add_theme_constant_override("outline_size", 5)
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return label

func _refresh_ui() -> void:
    if mission.is_empty():
        _box.visible = false
        return
    _box.visible = true
    _title.text = str(mission.get("title", ""))
    _objective.text = "• " + current_objective_text()
