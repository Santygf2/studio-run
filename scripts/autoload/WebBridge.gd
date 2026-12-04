extends Node

## Guitar Flash Edition — browser bridge (autoload `WebBridge`).
##
## When the game runs inside the Mansión Instrumental Web page
## (`OS.has_feature("web")`), every public method posts a JSON message to the
## embedding page through `window.parent` (when inside an iframe) and
## `window`. Target origin is always `window.location.origin`.
##
## On desktop the store button opens the local Next.js shop and the replay is
## copied to the clipboard; coupon notifications are record-only.
##
## Message contract (consumed by Fase 5 in mansion-instrumental):
##   { "type": "STUDIO_RUN_OPEN_PRODUCT",   "slug": String }
##   { "type": "STUDIO_RUN_COUPON_UNLOCKED","code": String }
##   { "type": "STUDIO_RUN_SHARE_REPLAY",   "replayParam": String, "url": String }

const DESKTOP_STORE_BASE_URL := "http://localhost:3000/productos/"
const DEFAULT_SHARE_BASE_URL := "http://localhost:3000/studio-run"

var _last_message: Dictionary = {}


## True when running as a Web export.
func is_web() -> bool:
	return OS.has_feature("web")


## Returns a copy of the most recently emitted bridge payload. Useful for
## headless tests, which cannot evaluate JavaScript.
func get_last_message() -> Dictionary:
	return _last_message.duplicate(true)


func clear_last_message() -> void:
	_last_message = {}


## Emits `{type: "STUDIO_RUN_OPEN_PRODUCT", slug}` in Web; on desktop it opens
## the shop detail page for `slug` in the default browser.
func open_product(slug: String) -> Dictionary:
	var clean := slug.strip_edges()
	if clean.is_empty():
		return {}
	var payload := {
		"type": "STUDIO_RUN_OPEN_PRODUCT",
		"slug": clean,
	}
	_emit_post_message(payload)
	if not is_web() and _can_open_shell():
		OS.shell_open(DESKTOP_STORE_BASE_URL + clean)
	return payload.duplicate(true)


## Emits `{type: "STUDIO_RUN_COUPON_UNLOCKED", code}`.
func notify_coupon(code: String) -> Dictionary:
	var clean := code.strip_edges()
	if clean.is_empty():
		return {}
	var payload := {
		"type": "STUDIO_RUN_COUPON_UNLOCKED",
		"code": clean,
	}
	_emit_post_message(payload)
	return payload.duplicate(true)


## Copies the full replay URL to the clipboard (native) and emits
## `{type: "STUDIO_RUN_SHARE_REPLAY", replayParam, url}`.
func share_replay(replay_param: String) -> Dictionary:
	var token := replay_param.strip_edges()
	if token.is_empty():
		return {}
	var share_url := build_share_url(token)
	var payload := {
		"type": "STUDIO_RUN_SHARE_REPLAY",
		"replayParam": token,
		"url": share_url,
	}
	_emit_post_message(payload)
	_copy_to_clipboard(share_url)
	return payload.duplicate(true)


## Absolute URL a replay token resolves to.
func build_share_url(replay_param: String) -> String:
	return _share_base_url() + "?replay=" + replay_param.strip_edges()


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

## Records the payload and, in Web, posts it from JavaScript. The payload is
## embedded with `JSON.stringify` so string values can never break out of the
## JS object literal (no quote injection).
func _emit_post_message(payload: Dictionary) -> void:
	_last_message = payload.duplicate(true)
	if not is_web():
		return

	var json_payload := JSON.stringify(payload)
	var script := (
		"(function () {"
		+ " var data = %s;" % json_payload
		+ " var origin = window.location.origin;"
		+ " if (window.parent && window.parent !== window) {"
		+ "   window.parent.postMessage(data, origin);"
		+ " }"
		+ " window.postMessage(data, origin);"
		+ " })();"
	)
	JavaScriptBridge.eval(script, true)


func _share_base_url() -> String:
	if is_web():
		var origin := str(JavaScriptBridge.eval("window.location.origin", true))
		if not origin.is_empty() and origin != "null":
			return origin.trim_suffix("/") + "/studio-run"
	return DEFAULT_SHARE_BASE_URL


func _copy_to_clipboard(text: String) -> void:
	if is_web():
		var script := (
			"(function (text) {"
			+ " try {"
			+ "   if (navigator.clipboard && navigator.clipboard.writeText) {"
			+ "     navigator.clipboard.writeText(text);"
			+ "   }"
			+ " } catch (e) {}"
			+ " })(%s);" % JSON.stringify(text)
		)
		JavaScriptBridge.eval(script, true)
		return
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)


func _can_open_shell() -> bool:
	return DisplayServer.get_name() != "headless" and not Engine.is_editor_hint()
