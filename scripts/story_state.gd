extends Node
# Etat narratif persistant : drapeaux, argent, relations, progression de mission, carnet.
# Sauvegarde dans user://story.cfg.

signal flag_changed(flag_name: String, value: bool)
signal money_changed(amount: int)

const SAVE_PATH: String = "user://story.cfg"
const REL_DEFAULTS: Dictionary = {"confiance": 50, "peur": 0, "dette": 0, "loyaute": 50}

var chapter: int = 1
var current_mission: String = ""
var mission_progress: Array = []
var completed_missions: Array = []
var money: int = 0
var flags: Dictionary = {}
var relations: Dictionary = {}
var notebook: Array = []

func _ready() -> void:
    load_game()

func new_game() -> void:
    chapter = 1
    current_mission = ""
    mission_progress = []
    completed_missions = []
    money = 0
    flags = {}
    relations = {}
    notebook = []
    save_game()

func has_flag(flag_name: String) -> bool:
    return bool(flags.get(flag_name, false))

func set_flag(flag_name: String, value: bool = true) -> void:
    if flags.has(flag_name) and has_flag(flag_name) == value:
        return
    flags[flag_name] = value
    flag_changed.emit(flag_name, value)

func add_money(amount: int) -> void:
    money = maxi(0, money + amount)
    money_changed.emit(money)

func spend_money(amount: int) -> bool:
    if money < amount:
        return false
    add_money(-amount)
    return true

func get_relation(who: String, key: String) -> int:
    var rel: Dictionary = relations.get(who, {})
    return int(rel.get(key, REL_DEFAULTS.get(key, 0)))

func change_relation(who: String, key: String, delta: int) -> void:
    if who == "":
        return
    var rel: Dictionary = relations.get(who, REL_DEFAULTS.duplicate())
    rel[key] = clampi(int(rel.get(key, REL_DEFAULTS.get(key, 0))) + delta, 0, 100)
    relations[who] = rel

func add_notebook_entry(entry: Dictionary) -> void:
    if entry.has("id"):
        for e in notebook:
            if e is Dictionary and e.get("id", "") == entry["id"]:
                return
    notebook.append(entry)

func is_mission_completed(mission_id: String) -> bool:
    return completed_missions.has(mission_id)

## Applique un bloc d'effets : set_flags, clear_flags, money, relations, notebook
func apply_effects(effects: Dictionary) -> void:
    for f in effects.get("set_flags", []):
        set_flag(str(f), true)
    for f in effects.get("clear_flags", []):
        set_flag(str(f), false)
    if effects.has("money"):
        add_money(int(effects["money"]))
    for r in effects.get("relations", []):
        change_relation(str(r.get("who", "")), str(r.get("key", "confiance")), int(r.get("delta", 0)))
    for e in effects.get("notebook", []):
        if e is Dictionary:
            add_notebook_entry(e)

func save_game() -> void:
    var cfg: ConfigFile = ConfigFile.new()
    cfg.set_value("story", "chapter", chapter)
    cfg.set_value("story", "current_mission", current_mission)
    cfg.set_value("story", "mission_progress", mission_progress)
    cfg.set_value("story", "completed_missions", completed_missions)
    cfg.set_value("story", "money", money)
    cfg.set_value("story", "flags", flags)
    cfg.set_value("story", "relations", relations)
    cfg.set_value("story", "notebook", notebook)
    var err: int = cfg.save(SAVE_PATH)
    if err != OK:
        push_warning("StoryState : sauvegarde impossible (%d)" % err)

func load_game() -> void:
    var cfg: ConfigFile = ConfigFile.new()
    if cfg.load(SAVE_PATH) != OK:
        return
    chapter = int(cfg.get_value("story", "chapter", 1))
    current_mission = str(cfg.get_value("story", "current_mission", ""))
    mission_progress = _as_array(cfg.get_value("story", "mission_progress", []))
    completed_missions = _as_array(cfg.get_value("story", "completed_missions", []))
    money = int(cfg.get_value("story", "money", 0))
    flags = _as_dict(cfg.get_value("story", "flags", {}))
    relations = _as_dict(cfg.get_value("story", "relations", {}))
    notebook = _as_array(cfg.get_value("story", "notebook", []))

func _as_array(v: Variant) -> Array:
    if v is Array:
        return v
    return []

func _as_dict(v: Variant) -> Dictionary:
    if v is Dictionary:
        return v
    return {}
