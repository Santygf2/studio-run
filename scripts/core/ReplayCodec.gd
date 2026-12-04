class_name ReplayCodec
extends RefCounted

## Guitar Flash Edition — Replay token codec.
##
## Serialises a finished song into a compact JSON payload and encodes it as
## Base64URL (`+` -> `-`, `/` -> `_`, padding `=` stripped) so it can travel
## in a `?replay=<token>` query parameter.
##
## Payload schema (version 1):
##   { "v": 1, "songId": String, "difficulty": String, "pieceId": String,
##     "score": int, "stars": int, "maxCombo": int, "seed": int }
##
## Both helpers are static: `ReplayCodec.encode_replay(data)` and
## `ReplayCodec.decode_replay(token)`.

const VERSION := 1
const MAX_SCORE := 99999999
const MAX_COMBO := 1000000

const BASE64URL_ALPHABET := (
	"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
)


## Encodes a run result dictionary into a Base64URL replay token.
static func encode_replay(data: Dictionary) -> String:
	var payload := {
		"v": VERSION,
		"songId": _as_string(data.get("songId", "")),
		"difficulty": _as_string(data.get("difficulty", "")),
		"pieceId": _as_string(data.get("pieceId", "")),
		"score": _as_int(data.get("score", 0), 0),
		"stars": clampi(_as_int(data.get("stars", 0), 0), 0, 3),
		"maxCombo": clampi(_as_int(data.get("maxCombo", 0), 0), 0, MAX_COMBO),
		"seed": _as_int(data.get("seed", 0), 0),
	}
	var json_text := JSON.stringify(payload)
	var encoded := Marshalls.raw_to_base64(json_text.to_utf8_buffer())
	return _to_base64url(encoded)


## Decodes a Base64URL replay token. Returns an empty dictionary for any
## malformed, truncated or non-version-1 payload (never throws).
static func decode_replay(token: String) -> Dictionary:
	var clean := token.strip_edges()
	if clean.is_empty():
		return {}

	# Accept a bare query string such as "?replay=<token>&foo=1" too.
	var marker := clean.find("replay=")
	if marker >= 0:
		clean = clean.substr(marker + "replay=".length())
	var amp := clean.find("&")
	if amp >= 0:
		clean = clean.substr(0, amp)
	clean = clean.uri_decode().strip_edges()

	# Tolerate padded input but validate the Base64URL alphabet afterwards.
	clean = clean.rstrip("=")
	clean = _to_base64url(clean)
	if clean.is_empty() or clean.length() % 4 == 1:
		return {}
	for index in range(clean.length()):
		if not _is_base64url_char(clean.unicode_at(index)):
			return {}

	var base64 := clean.replace("-", "+").replace("_", "/")
	while base64.length() % 4 != 0:
		base64 += "="
	var bytes := Marshalls.base64_to_raw(base64)
	if bytes.is_empty():
		return {}

	var parser := JSON.new()
	if parser.parse(bytes.get_string_from_utf8()) != OK:
		return {}
	var parsed: Variant = parser.data
	if not parsed is Dictionary:
		return {}
	var data: Dictionary = parsed
	if _as_int(data.get("v", 0), 0) != VERSION:
		return {}

	var song_id := _as_string(data.get("songId", ""))
	if song_id.is_empty():
		return {}

	return {
		"v": VERSION,
		"songId": song_id,
		"difficulty": _as_string(data.get("difficulty", "")),
		"pieceId": _as_string(data.get("pieceId", "")),
		"score": clampi(_as_int(data.get("score", 0), 0), 0, MAX_SCORE),
		"stars": clampi(_as_int(data.get("stars", 0), 0), 0, 3),
		"maxCombo": clampi(_as_int(data.get("maxCombo", 0), 0), 0, MAX_COMBO),
		"seed": _as_int(data.get("seed", 0), 0),
	}


static func _to_base64url(encoded: String) -> String:
	return encoded.replace("+", "-").replace("/", "_").replace("=", "")


static func _is_base64url_char(code: int) -> bool:
	return (
		(code >= 65 and code <= 90)      # A-Z
		or (code >= 97 and code <= 122)  # a-z
		or (code >= 48 and code <= 57)   # 0-9
		or code == 45                    # -
		or code == 95                    # _
	)


static func _as_string(value: Variant) -> String:
	return value if value is String else ""


static func _as_int(value: Variant, fallback: int) -> int:
	if value is int:
		return value
	if value is float:
		return int(value)
	if value is String and (value as String).is_valid_int():
		return int(value)
	return fallback
