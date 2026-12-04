class_name SaveManager
extends RefCounted

## Persistence layer:
## - Native: user://save.json
## - Web: localStorage["mansion-instrumental:studio-run:v1"]
##
## Version 3 adds the electric-guitar setlist (`unlockedSongs`, `songStars`).
## Loading is forward/backward compatible: unknown keys are ignored and missing
## keys are defaulted by GameState, so version-1/2 saves keep working. The
## localStorage key is intentionally unchanged.

const SAVE_PATH := "user://save.json"
const WEB_STORAGE_KEY := "mansion-instrumental:studio-run:v1"
const SAVE_VERSION := 3


static func save_state(state: Dictionary) -> bool:
	var payload: Dictionary = state.duplicate(true)
	payload["version"] = SAVE_VERSION
	var json_text := JSON.stringify(payload)
	if OS.has_feature("web"):
		return _save_web(json_text)
	return _save_native(json_text)


static func load_state() -> Dictionary:
	var raw := ""
	if OS.has_feature("web"):
		raw = _load_web()
	else:
		raw = _load_native()
	if raw.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		return parsed
	push_warning("SaveManager: save data is not a valid JSON object.")
	return {}


static func delete_save() -> void:
	if OS.has_feature("web"):
		var js := "window.localStorage.removeItem(%s);" % JSON.stringify(WEB_STORAGE_KEY)
		JavaScriptBridge.eval(js, true)
		return
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


static func _save_native(json_text: String) -> bool:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_error("SaveManager: cannot write %s (error %s)." % [SAVE_PATH, FileAccess.get_open_error()])
		return false
	file.store_string(json_text)
	file.close()
	return true


static func _load_native() -> String:
	if not FileAccess.file_exists(SAVE_PATH):
		return ""
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		push_error("SaveManager: cannot read %s (error %s)." % [SAVE_PATH, FileAccess.get_open_error()])
		return ""
	var raw := file.get_as_text()
	file.close()
	return raw


static func _save_web(json_text: String) -> bool:
	if not OS.has_feature("web"):
		return false
	var js := "window.localStorage.setItem(%s, %s);" % [
		JSON.stringify(WEB_STORAGE_KEY),
		JSON.stringify(json_text),
	]
	JavaScriptBridge.eval(js, true)
	return true


static func _load_web() -> String:
	if not OS.has_feature("web"):
		return ""
	var js := "window.localStorage.getItem(%s)" % JSON.stringify(WEB_STORAGE_KEY)
	var value: Variant = JavaScriptBridge.eval(js, true)
	if value == null:
		return ""
	return str(value)
