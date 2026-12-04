class_name SeedRng
extends RefCounted

## Deterministic card RNG for Studio Run.
## The same master seed plus room index always produces the same cards.

const RARITY_WEIGHTS := {
	"COMMON": 80.0,
	"UNCOMMON": 15.0,
	"RARE": 4.0,
	"LEGENDARY": 1.0,
}
const RARITY_ORDER := ["COMMON", "UNCOMMON", "RARE", "LEGENDARY"]
const ROOM_SEED_STRIDE := 104729

var master_seed: int = 0

var _rng: RandomNumberGenerator


func _init(p_seed: int = 0) -> void:
	master_seed = p_seed
	_rng = RandomNumberGenerator.new()
	_rng.seed = master_seed


## Returns a deterministic child RNG. Used by Fase 3C to vary note intensity
## and checkpoint drops without ever touching the player's save RNG.
func make_rng(salt: int = 0) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = master_seed + salt * ROOM_SEED_STRIDE
	return rng


## Rolls a rarity using the 80/15/4/1 weights.
func roll_rarity(rng: RandomNumberGenerator = null) -> String:
	var source: RandomNumberGenerator = rng if rng != null else _rng
	var roll := source.randf() * 100.0
	var cumulative := 0.0
	for rarity: String in RARITY_ORDER:
		cumulative += float(RARITY_WEIGHTS[rarity])
		if roll < cumulative:
			return rarity
	return RARITY_ORDER[RARITY_ORDER.size() - 1]


## Generates cards for one room without mutating the source piece list.
## `unlocked_genres` empty means no genre restriction.
## Cards are unique within the room and respect player level and genre locks.
func generate_room_cards(
	pieces: Array,
	card_count: int,
	room_index: int,
	player_level: int,
	unlocked_genres: Array = [],
	broken_chance: float = 0.0
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if card_count <= 0:
		return result

	var rng := _make_room_rng(room_index)
	var pool: Array[Dictionary] = []
	for item: Variant in pieces:
		if not item is Dictionary:
			continue
		var piece: Dictionary = item
		if int(piece.get("unlockLevel", 1)) > player_level:
			continue
		var genre := str(piece.get("genre", ""))
		if not unlocked_genres.is_empty() and not unlocked_genres.has(genre):
			continue
		pool.append(piece)

	if pool.is_empty():
		return result

	var chosen: Array[int] = []
	var target := mini(card_count, pool.size())
	for _i in range(target):
		var rarity := roll_rarity(rng)
		var index := _pick_index(pool, chosen, rarity, rng)
		if index < 0:
			break
		chosen.append(index)

	for index: int in chosen:
		var card: Dictionary = pool[index].duplicate(true)
		card["isBroken"] = broken_chance > 0.0 and rng.randf() < broken_chance
		result.append(card)

	return result


func _make_room_rng(room_index: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = master_seed + room_index * ROOM_SEED_STRIDE
	return rng


func _pick_index(
	pool: Array[Dictionary],
	excluded: Array[int],
	rarity: String,
	rng: RandomNumberGenerator
) -> int:
	var index := _random_index_of_rarity(pool, excluded, rarity, rng)
	if index >= 0:
		return index

	# Fallback: closest lower rarity, then closest higher rarity.
	var rarity_index := RARITY_ORDER.find(rarity)
	for step in range(1, RARITY_ORDER.size()):
		var lower := rarity_index - step
		if lower >= 0:
			index = _random_index_of_rarity(pool, excluded, RARITY_ORDER[lower], rng)
			if index >= 0:
				return index
		var higher := rarity_index + step
		if higher < RARITY_ORDER.size():
			index = _random_index_of_rarity(pool, excluded, RARITY_ORDER[higher], rng)
			if index >= 0:
				return index

	# Last resort: any remaining card.
	var remaining: Array[int] = []
	for i in range(pool.size()):
		if not excluded.has(i):
			remaining.append(i)
	if remaining.is_empty():
		return -1
	return remaining[rng.randi_range(0, remaining.size() - 1)]


func _random_index_of_rarity(
	pool: Array[Dictionary],
	excluded: Array[int],
	rarity: String,
	rng: RandomNumberGenerator
) -> int:
	var candidates: Array[int] = []
	for i in range(pool.size()):
		if excluded.has(i):
			continue
		if str(pool[i].get("rarity", "COMMON")) == rarity:
			candidates.append(i)
	if candidates.is_empty():
		return -1
	return candidates[rng.randi_range(0, candidates.size() - 1)]
