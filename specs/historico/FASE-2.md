# FASE 2 — Stems de Audio (80 BPM) y AudioDirector

## Objetivo
Generar 20 stems `.ogg` placeholder musicales (para pruebas reales inmediatas) y construir el motor de mezcla por capas sincronizadas en Sample mode.

## Tareas
1. Crear un script auxiliar (`tools/generate_placeholder_stems.py` o `.mjs` usando `ffmpeg`) que genere 20 archivos `.ogg` (OGG/Vorbis, 44.1kHz, estéreo o mono ligero `< 180 KB` c/u) en `assets/audio/stems/{rock,jazz,electronic}/`:
   - Duración exacta: **12.000 segundos** (4 compases a 80 BPM, 4/4).
   - Progresión armónica audible: **Am – F – C – G** (3s por acorde) con timbre/ritmo diferenciado por capa (`bass`, `rhythm`, `lead`, `arpeggio`, `fx`) y género (`rock`, `jazz`, `electronic`).
   - Generar también 1 archivo `assets/audio/sfx/studio_noise.ogg` (12s loop ruido ambiental) y SFX cortos de selección (`select_common.ogg`, `select_rare.ogg`, `select_legendary.ogg`).
   - Copiar los `.ogg` de stems también a `../mansion-instrumental/public/studio-run/audio/stems/` para el futuro Replay Web.
2. Configurar `.ogg.import` con `loop=true` para los stems (y Sample mode compatible con Web).
3. Crear Autoload `scripts/autoload/AudioDirector.gd`:
   - Mantiene un reloj maestro de loop (`0.0` a `12.0` s) y 1 `AudioStreamPlayer` por cada slot activo del set (más 1 player para `preview` y 1 para `studio_noise`).
   - `preview_piece(piece_id)`: reproduce 2 segundos aislados de ese stem y luego vuelve al estado normal.
   - `sync_layers(selected_pieces, volume_factor)`: activa los stems del set haciendo `play(master_pos)` para mantener sincronía rítmica exacta. Si hay 2 piezas en la misma capa, ajusta ganancia/panning leve para que ambas se escuchen.
   - Si una pieza tiene `isBroken = true`, aplica un bus de audio con `AudioEffectDistortion` leve.
   - Ajusta volumen de `studio_noise` inversamente a `volume_factor` (solo audible si `volume_factor < 1.0`).

## Criterio de Hecho
- Los 20 stems pesan `< 4 MB` en conjunto, duran 12.0s exactos y `AudioDirector` los mezcla sin desfase en Godot.