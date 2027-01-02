extends Node
# Dialogues : lit assets/data/story/dialogues/<id>.json et les affiche dans une boite en bas
# de l'ecran. Le jeu est en pause pendant la conversation.
#
# Utilisation : await DialogueManager.play("m01_sani")
#
# Format : {"id": "...", "start": "n1", "nodes": {"n1": {"speaker": "Sani", "text": "...",
#   "next": "n2", "effects": {...}, "choices": [{"text": "...", "next": "n3",
#   "effects": {...}, "require_flag": "X", "forbid_flag": "Y"}]}}}
# "next" vide ou absent = fin. "effects" : voir StoryState.apply_effects().

signal dialogue_started(dialogue_id: String)
signal dialogue_finished(dialogue_id: String)
signal advanced
signal choice_made(choice: Dictionary)

const DIALOGUES_DIR: String = "res://assets/data/story/dialogues/"
const GOLD: Color = Color(1.0, 0.72, 0.20)
const CHARS_PER_SECOND: float = 60.0

var active: bool = false
var _was_paused: bool = false
var _prev_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE
var _typing: bool = false
var _reveal: float = 0.0
var _layer: CanvasLayer
var _catcher: Control
var _box: PanelContainer
var _speaker: Label
var _text: Label
var _choices_box: VBoxContainer
var _hint: Label

func _ready() -> void:
    process_mode = Node.PROCESS_MODE_ALWAYS
    _build_ui()

func play(dialogue_id: String) -> void:
    if active:
        return
    var data: Dictionary = _load_dialogue(dialogue_id)
    if data.is_empty():
        return
    var nodes: Dictionary = data.get("nodes", {})
    var node_id: String = str(data.get("start", "start"))
    active = true
    _was_paused = get_tree().paused
    get_tree().paused = true
    if not GameSettings.is_mobile():
        _prev_mouse_mode = Input.mouse_mode
        Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    _layer.visible = true
    dialogue_started.emit(dialogue_id)
    while node_id != "" and nodes.has(node_id):
        var node: Dictionary = nodes[node_id]
        StoryState.apply_effects(node.get("effects", {}))
        node_id = await _show_node(node)
    _layer.visible = false
    if not GameSettings.is_mobile():
        Input.mouse_mode = _prev_mouse_mode
    get_tree().paused = _was_paused
    active = false
    dialogue_finished.emit(dialogue_id)

func _show_node(node: Dictionary) -> String:
    var speaker: String = str(node.get("speaker", ""))
    _speaker.text = speaker
    _speaker.visible = speaker != ""
    _text.text = str(node.get("text", ""))
    _text.visible_characters = 0
    _reveal = 0.0
    _typing = true
    _hint.visible = false
    _clear_choices()
    while _typing:
        await get_tree().process_frame
    var choices: Array = _valid_choices(node)
    if choices.is_empty():
        _hint.visible = true
        await advanced
        _hint.visible = false
        return str(node.get("next", ""))
    _build_choices(choices)
    var chosen: Dictionary = await choice_made
    _clear_choices()
    StoryState.apply_effects(chosen.get("effects", {}))
    return str(chosen.get("next", ""))

func _valid_choices(node: Dictionary) -> Array:
    var result: Array = []
    for c in node.get("choices", []):
        var cd: Dictionary = c
        var req: String = str(cd.get("require_flag", ""))
        var forbid: String = str(cd.get("forbid_flag", ""))
        if req != "" and not StoryState.has_flag(req):
            continue
        if forbid != "" and StoryState.has_flag(forbid):
            continue
        result.append(cd)
    return result

func _load_dialogue(dialogue_id: String) -> Dictionary:
    var path: String = DIALOGUES_DIR + dialogue_id + ".json"
    if not FileAccess.file_exists(path):
        push_error("DialogueManager : dialogue introuvable : " + path)
        return {}
    var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
    if not (data is Dictionary):
        push_error("DialogueManager : JSON illisible : " + path)
        return {}
    return data as Dictionary

# ---------- interface ----------

func _process(delta: float) -> void:
    if not _typing:
        return
    _reveal += delta * CHARS_PER_SECOND
    _text.visible_characters = int(_reveal)
    if int(_reveal) >= _text.text.length():
        _finish_typing()

func _finish_typing() -> void:
    _text.visible_characters = -1
    _typing = false

func _input(event: InputEvent) -> void:
    if active and event.is_action_pressed("ui_accept"):
        get_viewport().set_input_as_handled()
        _on_tap()

func _on_catcher_input(event: InputEvent) -> void:
    var tapped: bool = false
    if event is InputEventScreenTouch and event.pressed:
        tapped = true
    elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
        tapped = true
    if tapped:
        _on_tap()

func _on_tap() -> void:
    if _typing:
        _finish_typing()
    elif _hint.visible:
        advanced.emit()

func _build_ui() -> void:
    _layer = CanvasLayer.new()
    _layer.layer = 7
    _layer.visible = false
    add_child(_layer)

    _catcher = Control.new()
    _catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
    _catcher.mouse_filter = Control.MOUSE_FILTER_STOP
    _catcher.gui_input.connect(_on_catcher_input)
    _layer.add_child(_catcher)

    _box = PanelContainer.new()
    _box.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
    _box.grow_vertical = Control.GROW_DIRECTION_BEGIN
    _box.offset_left = 40.0
    _box.offset_right = -40.0
    _box.offset_bottom = -24.0
    _box.custom_minimum_size = Vector2(0.0, 150.0)
    _box.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var style: StyleBoxFlat = StyleBoxFlat.new()
    style.bg_color = Color(0.04, 0.06, 0.10, 0.93)
    style.set_corner_radius_all(12)
    style.border_width_left = 4
    style.border_color = GOLD
    style.content_margin_left = 22.0
    style.content_margin_right = 22.0
    style.content_margin_top = 14.0
    style.content_margin_bottom = 14.0
    _box.add_theme_stylebox_override("panel", style)
    _layer.add_child(_box)

    var vbox: VBoxContainer = VBoxContainer.new()
    vbox.add_theme_constant_override("separation", 8)
    vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _box.add_child(vbox)

    _speaker = Label.new()
    _speaker.add_theme_font_size_override("font_size", 24)
    _speaker.add_theme_color_override("font_color", GOLD)
    _speaker.mouse_filter = Control.MOUSE_FILTER_IGNORE
    vbox.add_child(_speaker)

    _text = Label.new()
    _text.add_theme_font_size_override("font_size", 26)
    _text.add_theme_color_override("font_color", Color.WHITE)
    _text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _text.mouse_filter = Control.MOUSE_FILTER_IGNORE
    vbox.add_child(_text)

    _choices_box = VBoxContainer.new()
    _choices_box.add_theme_constant_override("separation", 8)
    _choices_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
    vbox.add_child(_choices_box)

    _hint = Label.new()
    _hint.text = "▼"
    _hint.add_theme_font_size_override("font_size", 20)
    _hint.add_theme_color_override("font_color", GOLD)
    _hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    _hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _hint.visible = false
    vbox.add_child(_hint)

func _clear_choices() -> void:
    for child in _choices_box.get_children():
        child.queue_free()

func _build_choices(choices: Array) -> void:
    for c in choices:
        var b: Button = Button.new()
        b.text = str(c.get("text", ""))
        b.alignment = HORIZONTAL_ALIGNMENT_LEFT
        b.focus_mode = Control.FOCUS_NONE
        b.custom_minimum_size = Vector2(0.0, 52.0)
        b.add_theme_font_size_override("font_size", 24)
        b.add_theme_color_override("font_color", Color.WHITE)
        b.add_theme_stylebox_override("normal", _button_style(Color(0.12, 0.15, 0.22, 1.0)))
        b.add_theme_stylebox_override("hover", _button_style(Color(0.20, 0.24, 0.34, 1.0)))
        b.add_theme_stylebox_override("pressed", _button_style(Color(0.30, 0.24, 0.10, 1.0)))
        b.pressed.connect(_on_choice_pressed.bind(c))
        _choices_box.add_child(b)

func _button_style(bg: Color) -> StyleBoxFlat:
    var s: StyleBoxFlat = StyleBoxFlat.new()
    s.bg_color = bg
    s.set_corner_radius_all(8)
    s.set_border_width_all(1)
    s.border_color = GOLD
    s.content_margin_left = 16.0
    s.content_margin_right = 16.0
    s.content_margin_top = 8.0
    s.content_margin_bottom = 8.0
    return s

func _on_choice_pressed(choice: Dictionary) -> void:
    if _choices_box.get_child_count() == 0:
        return
    choice_made.emit(choice)
