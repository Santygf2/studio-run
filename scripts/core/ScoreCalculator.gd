class_name ScoreCalculator
extends RefCounted

## Pure scoring rules for Studio Run. No engine state, no side effects.

const RARITY_SCORES := {
	"COMMON": 10,
	"UNCOMMON": 25,
	"RARE": 50,
	"LEGENDARY": 100,
}
const BROKEN_MULTIPLIER := 1.5
const FUSION_BONUS := 0.20
const RARE_BONUS := 0.10
const LEGENDARY_BONUS := 0.25
const COHERENCE_PENALTY := 5
const DEFAULT_NOISE_START_ROOM := 4


## Returns the exact breakdown required by docs/FASE-1.md.
## `room_index` is 1-based. `studio` is the entry from data/studios.json.
static func calculate(selected: Array, studio: Dictionary = {}, room_index: int = 1) -> Dictionary:
	var sum_pieces := 0.0
	var genre_counts := {}
	var genre_order: Array[String] = []
	var rare_count := 0
	var legendary_count := 0
	var strong_count := 0

	for item: Variant in selected:
		if not item is Dictionary:
			continue
		var piece: Dictionary = item
		var rarity := str(piece.get("rarity", "COMMON")).to_upper()
		var base := float(piece.get("baseScore", RARITY_SCORES.get(rarity, 10)))
		if bool(piece.get("isBroken", false)):
			base *= BROKEN_MULTIPLIER
		sum_pieces += base

		var genre := str(piece.get("genre", ""))
		if not genre.is_empty():
			if not genre_counts.has(genre):
				genre_counts[genre] = 0
				genre_order.append(genre)
			genre_counts[genre] = int(genre_counts[genre]) + 1

		if rarity == "RARE":
			rare_count += 1
		elif rarity == "LEGENDARY":
			legendary_count += 1

		if bool(piece.get("isStrongVolume", false)):
			strong_count += 1

	var dominant_genre := ""
	var dominant_count := 0
	# Ties are resolved by first appearance so the result is deterministic.
	for genre: String in genre_order:
		var count := int(genre_counts[genre])
		if count > dominant_count:
			dominant_count = count
			dominant_genre = genre

	var broken_outside := 0
	for item: Variant in selected:
		if not item is Dictionary:
			continue
		var piece: Dictionary = item
		if bool(piece.get("isBroken", false)) and str(piece.get("genre", "")) != dominant_genre:
			broken_outside += 1

	var fusion_bonus := FUSION_BONUS if genre_counts.size() >= 2 else 0.0
	var rarity_bonus := rare_count * RARE_BONUS + legendary_count * LEGENDARY_BONUS
	var coherence_penalty := broken_outside * COHERENCE_PENALTY

	var volume_factor := 1.0
	var noise_start_room := int(studio.get("noiseStartRoom", DEFAULT_NOISE_START_ROOM))
	var studio_has_noise_room := int(studio.get("rooms", 0)) >= noise_start_room
	if studio_has_noise_room and room_index >= noise_start_room:
		volume_factor = clampf(0.6 + 0.2 * float(strong_count), 0.6, 1.0)

	var raw_total := (
		sum_pieces
		* (1.0 + fusion_bonus)
		* (1.0 + rarity_bonus)
		* volume_factor
		- float(coherence_penalty)
	)
	var total := maxi(0, int(round(raw_total)))

	return {
		"base": sum_pieces,
		"sumPieces": sum_pieces,
		"fusionBonus": fusion_bonus,
		"rarityBonus": rarity_bonus,
		"volumeFactor": volume_factor,
		"coherencePenalty": coherence_penalty,
		"total": total,
		"strongCount": strong_count,
		"dominantGenre": dominant_genre,
		"rareCount": rare_count,
		"legendaryCount": legendary_count,
	}
