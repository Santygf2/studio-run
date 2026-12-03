# FASE 1 — Datos, Reglas Puras y Persistencia

## Objetivo
Implementar el núcleo lógico determinista del juego en GDScript (sin UI final ni audio aún) + datos JSON de las 20 piezas y 3 estudios.

## Tareas
1. Crear `data/studios.json` con exactamente 3 estudios:
   - `garage`: 3 salas, 3 cards/sala, `unlockTotalScore: 0`, sin mecánicas especiales.
   - `club`: 4 salas, 3 cards/sala, `unlockTotalScore: 250`, `enableBrokenPieces: true`, `noiseStartRoom: 4`.
   - `studio_pro`: 5 salas, 4 cards/sala, `unlockTotalScore: 800`, `enableBrokenPieces: true`, `enableMixRoom: true`, `noiseStartRoom: 4`.
2. Crear `data/pieces.json` con exactamente **20 piezas** repartidas en 3 géneros (`rock`, `jazz`, `electronic`), 5 capas (`bass`, `rhythm`, `lead`, `arpeggio`, `fx`), 4 rarezas (`COMMON` 10pts, `UNCOMMON` 25pts, `RARE` 50pts, `LEGENDARY` 100pts), `isStrongVolume` (`true` para batería/amplificador/bajo), `unlockLevel` (`1..10`) y `productSlug` real de `../mansion-instrumental/src/data/`.
3. Crear `scripts/core/SeedRng.gd`: `RandomNumberGenerator` determinista por `seed` para generar las cards de cada sala según pesos de rareza (80/15/4/1) y nivel del jugador.
4. Crear `scripts/core/ScoreCalculator.gd` con función pura que implemente la fórmula exacta:
   - Pieza rota: `baseScore * 1.5`.
   - `fusionBonus`: `0.20` si hay `>= 2` géneros distintos en el set.
   - `rarityBonus`: `+0.10` por cada `RARE`, `+0.25` por cada `LEGENDARY`.
   - `volumeFactor`: `1.0` en salas 1–3; `clamp(0.6 + 0.2 * strongCount, 0.6, 1.0)` si el estudio tiene sala 4+.
   - `coherencePenalty`: `5` pts por cada pieza rota cuyo género sea distinto al género dominante del set.
   - `total = max(0, round(sumPieces * (1 + fusionBonus) * (1 + rarityBonus) * volumeFactor - coherencePenalty))`.
5. Crear Autoload `scripts/autoload/GameState.gd` + `SaveManager.gd`:
   - Progresión Niveles 1–10 (N5 desbloquea `jazz` + `studio_pro`; N8 desbloquea `electronic`; N10 desbloquea `maxSlots = 6`).
   - Desbloqueo de cupones fijos: `STUDIO-RARE-10` (1.ª `RARE`), `STUDIO-LEGEND-15` (1.ª `LEGENDARY`), `STUDIO-HALF-20` (`>= 10/20` piezas en colección).
   - Persistencia en `user://save.json` en nativo y en `localStorage["mansion-instrumental:studio-run:v1"]` cuando `OS.has_feature("web")`.
6. Crear script de verificación rápida ejecutable por CLI (`godot --headless --script ...`) que pruebe RNG, fórmula con pieza rota/fusión/ruido y guardado/carga.

## Criterio de Hecho
- Los tests headless pasan con 0 errores de consola/parser en GDScript.