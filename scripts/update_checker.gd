extends Node
# Niger Streets - Vérification automatique de mise à jour (autoload).
# Au lancement (après CHECK_DELAY), interroge la dernière release GitHub et compare
# le numéro de build (bNN) avec la version installée (config/version, remplie par la CI).
# Si une version plus récente existe : popup dorée, TÉLÉCHARGEMENT DANS L'APPLI
# par le DownloadManager d'Android (notification système, comme NigerStudy)
# puis installation par l'écran système Android (plugin UpdateInstaller).
# Repli navigateur si le plugin est absent (build sans gradle) ou si l'installation échoue.
# Silencieux en cas d'absence de réseau, d'erreur API ou de version d'éditeur (sans bNN).

const API_URL: String = "https://api.github.com/repos/kidasniger/NigerStreets/releases/latest"
const CHECK_DELAY: float = 4.0
const APK_SAVE_PATH: String = "user://update.apk"
const APK_META_PATH: String = "user://update.json"   # {tag, size, url} de l'APK téléchargé
const APK_MIN_SIZE: int = 1048576   # un vrai APK fait ~43 Mo ; en dessous : téléchargement tronqué

## true tant qu'une popup de mise à jour est affichée (le splash ne doit pas démarrer le jeu)
var popup_open: bool = false

var _http: HTTPRequest = null
var _popup_layer: CanvasLayer = null
var _apk_url: String = ""
var _tag: String = ""
var _apk_size: int = 0
var _already_downloaded: bool = false
var _plugin_connected: bool = false
var _dl_http: HTTPRequest = null
var _downloaded_path: String = ""   # chemin de l'APK téléchargé par le DownloadManager
var _msg: Label = null
var _progress: Label = null
var _buttons_box: HBoxContainer = null
var _manual_cb := Callable()   # résultat d'une vérification manuelle (bouton des réglages)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # la progression doit vivre même en pause
	# Version Web : le site est toujours à jour, et un APK Android ne s'installe pas
	# depuis un navigateur → aucune vérification de release.
	if OS.has_feature("web"):
		return
	get_tree().create_timer(CHECK_DELAY).timeout.connect(_check)

func _process(_delta: float) -> void:
	if _progress != null and _dl_http != null:
		var total: int = _dl_http.get_body_size()
		var done: int = _dl_http.get_downloaded_bytes()
		if total > 0:
			_progress.text = "Téléchargement… %d %%" % (100 * done / total)
		else:
			_progress.text = "Téléchargement… %d Mo" % (done / 1048576)

## Vérification manuelle (bouton « Rechercher les mises à jour » des réglages).
## Callback appelé avec un message de statut : chaîne vide si une mise à jour
## existe (la popup d'installation s'ouvre à la place).
func check_manual(on_done: Callable) -> void:
	if OS.has_feature("web"):
		if on_done.is_valid():
			on_done.call("La version Web est toujours à jour.")
		return
	if popup_open or _http != null:
		if on_done.is_valid():
			on_done.call("" if popup_open else "Une vérification est déjà en cours…")
		return
	_manual_cb = on_done
	_check()

func _check() -> void:
	var local_build: int = _build_number(str(ProjectSettings.get_setting("application/config/version", "1.0")))
	_cleanup_obsolete_apk(local_build)
	if local_build <= 0:
		_finish_manual("Vérification impossible : numéro de build inconnu (éditeur).")
		return   # version d'éditeur sans numéro de build : rien à vérifier
	_http = HTTPRequest.new()
	_http.timeout = 10.0
	_http.request_completed.connect(_on_response)
	add_child(_http)
	var headers: PackedStringArray = PackedStringArray([
		"Accept: application/vnd.github+json",
		"User-Agent: NigerStreets-UpdateCheck",
	])
	if _http.request(API_URL, headers) != OK:
		_finish_manual("Vérification impossible : connexion Internet requise.")
		_cleanup()

## Supprime l'APK téléchargé et ses métadonnées.
func _delete_old_apk() -> void:
	var dir := DirAccess.open("user://")
	if dir == null:
		return
	if dir.file_exists("update.apk"):
		dir.remove("update.apk")
	if dir.file_exists("update.json"):
		dir.remove("update.json")
	if dir.dir_exists("updates"):
		for f in DirAccess.get_files_at("user://updates"):
			dir.remove("updates/" + f)
		dir.remove("updates")

## Métadonnées de l'APK déjà téléchargé ({} si aucune).
func _read_apk_meta() -> Dictionary:
	if not FileAccess.file_exists(APK_META_PATH):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(APK_META_PATH))
	return data if data is Dictionary else {}

func _save_apk_meta() -> void:
	var f := FileAccess.open(APK_META_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"tag": _tag, "size": _apk_size, "url": _apk_url}))
		f.close()

func _downloaded_apk_size() -> int:
	var f := FileAccess.open(APK_SAVE_PATH, FileAccess.READ)
	if f == null:
		return 0
	var size: int = f.get_length()
	f.close()
	return size

## Ne supprime l'APK téléchargé que s'il est devenu inutile (version déjà
## installée ou dépassée). Avant : supprimé à chaque vérification, donc le
## téléchargement repartait de zéro à chaque lancement.
func _cleanup_obsolete_apk(local_build: int) -> void:
	var meta := _read_apk_meta()
	if meta.is_empty():
		return   # APK sans métadonnées (ancienne version) : gardé, vérifié par la taille
	if _build_number(str(meta.get("tag", ""))) <= local_build:
		_delete_old_apk()

## L'APK déjà présent correspond-il à la release proposée ? (tag + taille exacte)
func _apk_already_downloaded(tag: String, asset_size: int) -> bool:
	var size: int = _downloaded_apk_size()
	if size < APK_MIN_SIZE:
		return false
	if asset_size > 0 and size != asset_size:
		return false
	var meta := _read_apk_meta()
	if not meta.is_empty() and str(meta.get("tag", "")) != tag:
		return false
	return true

func _on_response(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var remote_build: int = 0
	var apk_url: String = ""
	var tag: String = ""
	var size_mb: int = 0
	var asset_size: int = 0
	if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
		var data: Variant = JSON.parse_string(body.get_string_from_utf8())
		if data is Dictionary:
			tag = str(data.get("tag_name", ""))
			remote_build = _build_number(tag)
			var assets: Variant = data.get("assets", [])
			if assets is Array:
				for a: Variant in assets:
					if a is Dictionary and str(a.get("name", "")).ends_with(".apk"):
						apk_url = str(a.get("browser_download_url", ""))
						asset_size = int(a.get("size", 0))
						size_mb = int(float(asset_size) / 1048576.0)
						break
			if apk_url.is_empty():
				apk_url = str(data.get("html_url", ""))
	var local_build: int = _build_number(str(ProjectSettings.get_setting("application/config/version", "1.0")))
	if remote_build > local_build and not apk_url.is_empty():
		_apk_size = asset_size
		_already_downloaded = _apk_already_downloaded(tag, asset_size)
		_show_popup(tag, apk_url, local_build, size_mb)
		_finish_manual("Nouvelle version %s trouvée" % tag)
	else:
		_finish_manual("Vous avez déjà la dernière version (b%d)" % local_build if response_code == 200 else "Vérification impossible : connexion Internet requise.")
	_cleanup()

## Termine une vérification manuelle avec un message (auto-check : callback vide)
func _finish_manual(msg: String) -> void:
	if _manual_cb.is_valid():
		var cb := _manual_cb
		_manual_cb = Callable()
		cb.call(msg)

## Extrait le numéro de build d'une chaîne « 1.0-b12 » ou « v1.0-b12 » (0 si absent/invalide)
func _build_number(version: String) -> int:
	var idx := version.rfind("b")
	if idx < 0:
		return 0
	var suffix := version.substr(idx + 1)
	return int(suffix) if suffix.is_valid_int() else 0

func _cleanup() -> void:
	if _http != null:
		_http.queue_free()
		_http = null

## Plugin Android « UpdateInstaller » (null si build sans gradle)
func _get_installer_plugin() -> Object:
	if Engine.has_singleton("UpdateInstaller"):
		var plugin: Object = Engine.get_singleton("UpdateInstaller")
		if not _plugin_connected and plugin.has_signal("install_status"):
			plugin.install_status.connect(_on_install_status)
			if plugin.has_signal("download_progress"):
				plugin.download_progress.connect(_on_download_progress)
			if plugin.has_signal("download_done"):
				plugin.download_done.connect(_on_system_download_done)
			_plugin_connected = true
		return plugin
	return null

## Retour du plugin Android : statut PackageInstaller (-1 = confirmation
## demandée, 0 = installé, >0 = échec). Avant, les échecs étaient silencieux.
func _on_install_status(status: int, message: String) -> void:
	if status == 0:
		_delete_old_apk()
		_already_downloaded = false
		if popup_open:
			_progress.visible = false
			_set_message("Mise à jour installée. Relancez Niger Streets pour en profiter.")
			_set_buttons([["Fermer", _close_popup]])
		return
	if status == -1 or not popup_open:
		return   # confirmation système affichée, ou popup déjà fermée
	_progress.visible = false
	var reason: String = message
	if reason.is_empty():
		reason = "Android a refusé l'installation (code %d)." % status
	_set_message("L'installation n'a pas abouti : %s\nL'APK téléchargé est conservé, vous pouvez réessayer sans le retélécharger." % reason)
	var defs: Array = [["Réessayer l'installation", _install_downloaded]]
	if status == 2:   # STATUS_FAILURE_BLOCKED : autorisation manquante
		defs.append(["Autoriser l'installation", func() -> void:
			var plugin := _get_installer_plugin()
			if plugin != null:
				plugin.openUnknownSourceSettings()])
	defs.append(["Ouvrir dans le navigateur", _open_in_browser])
	defs.append(["Plus tard", _close_popup])
	_set_buttons(defs)

# ------------------------------------------------------------------ popup

func _show_popup(tag: String, apk_url: String, local_build: int, size_mb: int) -> void:
	if popup_open:
		return
	popup_open = true
	_apk_url = apk_url
	_tag = tag
	_popup_layer = CanvasLayer.new()
	_popup_layer.layer = 20
	add_child(_popup_layer)

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP   # bloque les appuis derrière la popup
	root.process_mode = Node.PROCESS_MODE_ALWAYS
	_popup_layer.add_child(root)

	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.08, 0.12, 0.97)
	sb.border_color = Color(1.0, 0.72, 0.20)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 30.0
	sb.content_margin_right = 30.0
	sb.content_margin_top = 24.0
	sb.content_margin_bottom = 22.0
	panel.add_theme_stylebox_override("panel", sb)
	center.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	vbox.custom_minimum_size = Vector2(520, 0)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "Nouvelle mise à jour disponible"
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", Color(1.0, 0.72, 0.20))
	title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	title.add_theme_constant_override("outline_size", 4)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	var size_txt: String = "" if size_mb <= 0 else ", %d Mo" % size_mb
	var body := Label.new()
	if _already_downloaded:
		body.text = "Version %s disponible (installée : b%d%s).\n\nElle est déjà téléchargée sur cet appareil : l'installation peut démarrer tout de suite, sans retélécharger." % [tag, local_build, size_txt]
	else:
		body.text = "Version %s disponible (installée : b%d%s).\n\nTéléchargement et installation directement dans l'application." % [tag, local_build, size_txt]
	body.add_theme_font_size_override("font_size", 17)
	body.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(body)

	_msg = Label.new()
	_msg.add_theme_font_size_override("font_size", 15)
	_msg.add_theme_color_override("font_color", Color(1.0, 0.85, 0.55))
	_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_msg.visible = false
	vbox.add_child(_msg)

	_progress = Label.new()
	_progress.add_theme_font_size_override("font_size", 19)
	_progress.add_theme_color_override("font_color", Color(1.0, 0.72, 0.20))
	_progress.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_progress.visible = false
	vbox.add_child(_progress)

	_buttons_box = HBoxContainer.new()
	_buttons_box.add_theme_constant_override("separation", 12)
	_buttons_box.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(_buttons_box)

	if _already_downloaded:
		_set_buttons([
			["Installer la mise à jour", _on_install_pressed],
			["Retélécharger", _begin_download],
			["Plus tard", _close_popup],
		])
	else:
		_set_buttons([
			["Télécharger et installer", _on_install_pressed],
			["Plus tard", _close_popup],
		])

## Remplace les boutons affichés (liste de paires [texte, callable]) ; le premier est accentué
func _set_buttons(defs: Array) -> void:
	for c in _buttons_box.get_children():
		c.queue_free()
	for i in range(defs.size()):
		var d: Variant = defs[i]
		var b := Button.new()
		b.text = str(d[0])
		b.custom_minimum_size = Vector2(0, 52)
		b.add_theme_font_size_override("font_size", 18)
		_style_button(b, i == 0)
		b.pressed.connect(d[1])
		_buttons_box.add_child(b)

func _set_message(txt: String) -> void:
	if _msg != null:
		_msg.text = txt
		_msg.visible = true

# ------------------------------------------------------------------ flux d'installation

func _on_install_pressed() -> void:
	if _already_downloaded:
		_install_downloaded()
	else:
		_begin_download()

## Installe l'APK déjà téléchargé (aucun retéléchargement).
func _install_downloaded() -> void:
	var plugin := _get_installer_plugin()
	if plugin == null:
		# build sans gradle : ancien comportement (navigateur)
		OS.shell_open(_apk_url)
		_close_popup()
		return
	if not plugin.canRequestInstall():
		_set_message("Android demande l'autorisation d'installer des applications inconnues. Activez-la pour Niger Streets, revenez ici, puis appuyez sur « Installer ».")
		_set_buttons([
			["Autoriser l'installation", func() -> void: plugin.openUnknownSourceSettings()],
			["Installer", _install_downloaded],
			["Plus tard", _close_popup],
		])
		return
	if _msg != null:
		_msg.visible = false
	_progress.text = "Préparation de l'installation…"
	_progress.visible = true
	_set_buttons([])
	var abs_path: String = _downloaded_path if not _downloaded_path.is_empty() else ProjectSettings.globalize_path(APK_SAVE_PATH)
	if plugin.installApk(abs_path):
		_progress.visible = false
		_set_message("Android vous demande de confirmer l'installation de la version %s." % _tag)
		_set_buttons([
			["Fermer", _close_popup],
			["Ouvrir dans le navigateur", _open_in_browser],
		])
	else:
		_progress.visible = false
		_set_message("L'installation n'a pas pu démarrer. L'APK téléchargé est conservé : réessayez, ou ouvrez le lien dans le navigateur.")
		_set_buttons([
			["Réessayer l'installation", _install_downloaded],
			["Ouvrir dans le navigateur", _open_in_browser],
			["Plus tard", _close_popup],
		])

## Phase 1 : téléchargement de l'APK. Comme NigerStudy : DownloadManager
## d'Android (notification système) si le plugin est là, sinon HTTPRequest.
func _begin_download() -> void:
	if _msg != null:
		_msg.visible = false
	_already_downloaded = false
	_progress.text = "Téléchargement… 0 %"
	_progress.visible = true
	_set_buttons([])
	var plugin := _get_installer_plugin()
	if plugin != null and plugin.has_method("downloadApk"):
		_set_message("Téléchargement par Android : vous pouvez suivre la progression dans la notification, même en quittant le jeu.")
		if plugin.downloadApk(_apk_url, _tag):
			return
	_dl_http = HTTPRequest.new()
	_dl_http.download_file = APK_SAVE_PATH
	_dl_http.timeout = 600.0   # 43 Mo sur une connexion mobile lente
	_dl_http.request_completed.connect(_on_download_completed)
	add_child(_dl_http)
	var headers: PackedStringArray = PackedStringArray(["User-Agent: NigerStreets-UpdateDownload"])
	if _dl_http.request(_apk_url, headers) != OK:
		_show_download_error()

func _on_download_progress(percent: int) -> void:
	if _progress != null:
		_progress.text = "Téléchargement… %d %%" % percent
		_progress.visible = true

## Fin du téléchargement système (DownloadManager) : installation immédiate,
## comme NigerStudy. L'APK reste dans le dossier Download de l'appli.
func _on_system_download_done(success: bool, path: String) -> void:
	if not success or path.is_empty():
		_show_download_error()
		return
	_downloaded_path = path
	_already_downloaded = true
	_install_downloaded()

func _on_download_completed(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	var size := 0
	var f := FileAccess.open(APK_SAVE_PATH, FileAccess.READ)
	if f != null:
		size = f.get_length()
		f.close()
	var ok := result == HTTPRequest.RESULT_SUCCESS and response_code == 200 and size >= APK_MIN_SIZE \
		and (_apk_size <= 0 or size == _apk_size)
	_cleanup_dl()
	if not ok:
		_show_download_error()
		return
	# Téléchargement complet : on le mémorise pour ne jamais le refaire, même
	# si l'installation est annulée ou échoue ensuite.
	_apk_size = size
	_already_downloaded = true
	_save_apk_meta()
	_install_downloaded()

## Secours : ouvre la page de téléchargement dans le navigateur (la popup reste affichée)
func _open_in_browser() -> void:
	OS.shell_open(_apk_url)

func _build_tag() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))

func _show_download_error() -> void:
	_progress.visible = false
	_set_message("Échec du téléchargement (fichier incomplet ou connexion coupée). Vérifiez votre connexion Internet puis réessayez.")
	_set_buttons([
		["Réessayer", _begin_download],
		["Ouvrir dans le navigateur", func() -> void:
			OS.shell_open(_apk_url)
			_close_popup()],
		["Plus tard", _close_popup],
	])

func _cleanup_dl() -> void:
	if _dl_http != null:
		_dl_http.queue_free()
		_dl_http = null

func _close_popup() -> void:
	popup_open = false
	_cleanup_dl()
	_msg = null
	_progress = null
	_buttons_box = null
	if _popup_layer != null:
		_popup_layer.queue_free()
		_popup_layer = null

func _style_button(b: Button, accent: bool) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(1.0, 0.72, 0.20) if accent else Color(0.10, 0.13, 0.18, 0.98)
	normal.set_corner_radius_all(8)
	if not accent:
		normal.border_color = Color(1, 1, 1, 0.22)
		normal.set_border_width_all(2)
	var pressed := StyleBoxFlat.new()
	pressed.bg_color = Color(1.0, 0.62, 0.10) if accent else Color(0.18, 0.22, 0.30, 0.98)
	pressed.set_corner_radius_all(8)
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(1.0, 0.78, 0.32) if accent else Color(0.14, 0.18, 0.25, 0.98)
	hover.set_corner_radius_all(8)
	for sbx in [normal, pressed, hover]:
		sbx.content_margin_left = 16.0
		sbx.content_margin_right = 16.0
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", Color(0.06, 0.07, 0.09) if accent else Color(1, 1, 1, 0.95))
	b.add_theme_color_override("font_hover_color", Color(0.06, 0.07, 0.09))
	b.add_theme_color_override("font_pressed_color", Color(0.06, 0.07, 0.09))
