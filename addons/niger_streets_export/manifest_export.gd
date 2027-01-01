@tool
extends EditorExportPlugin
# Niger Streets — meta-data du plugin Android « UpdateInstaller ».
# Godot génère le manifeste final (src/release/AndroidManifest.xml) à chaque
# export ; le hook ci-dessous ajoute la balise meta-data DANS ce manifeste, donc
# elle arrive toujours dans l'APK. À l'exécution, Godot Android la lit pour
# instancier le GodotPlugin et exposer le singleton « UpdateInstaller » à
# GDScript (installation d'APK dans l'appli : téléchargement → intent système →
# suppression du fichier, comme MusicPro).

const DEFAULT_PACKAGE := "com.godot.game"

func _get_name() -> String:
	return "NigerStreetsManifestExport"

## Package réel du template : relu depuis GodotApp.java (recopié et re-packagé
## par scripts/setup_android_plugin.sh) pour rester en phase avec la classe compilée.
func _plugin_class() -> String:
	var app_java := "res://android/build/src/main/java/com/godot/game/GodotApp.java"
	if FileAccess.file_exists(app_java):
		var txt := FileAccess.get_file_as_string(app_java)
		var idx := txt.find("package ")
		if idx >= 0:
			var end := txt.find(";", idx)
			if end > idx:
				var pkg := txt.substr(idx + 8, end - idx - 8).strip_edges()
				if not pkg.is_empty():
					return pkg + ".UpdateInstaller"
	return DEFAULT_PACKAGE + ".UpdateInstaller"

## Sans ce hook, EditorExportPlugin::supports_platform renvoie faux par défaut
## et les hooks de manifeste ne sont jamais interrogés.
func _supports_platform(_platform) -> bool:
	return true

func _get_android_manifest_application_element_contents(_platform, _debug) -> String:
	# meta-data du plugin + FileProvider pour l'écran d'installation système
	# (même méthode que NigerStudy : autorité « package.files », chemins dans
	# res/xml/file_paths.xml écrit par scripts/setup_android_plugin.sh)
	var pkg := _plugin_class().trim_suffix(".UpdateInstaller")
	return "\n        <meta-data android:name=\"org.godotengine.plugin.v2.UpdateInstaller\" android:value=\"%s\" />\n        <provider android:name=\"androidx.core.content.FileProvider\" android:authorities=\"%s.files\" android:exported=\"false\" android:grantUriPermissions=\"true\" tools:replace=\"android:authorities\">\n            <meta-data android:name=\"android.support.FILE_PROVIDER_PATHS\" android:resource=\"@xml/file_paths\" tools:replace=\"android:resource\" />\n        </provider>\n" % [_plugin_class(), pkg]
