# PLAN.md — Studio Run (MVP Fase 1)

## Contexto
Juego roguelite musical en **Godot 4.3 LTS (GDScript, Compatibility, Portrait 720x1280, Single-Threaded Web)** embebido en **Mansión Instrumental** (`/studio-run`).
Estética: `#0F1115` fondo, `#181B20` tarjetas, `#F59E0B` acento ámbar.

## Reglas Inquebrantables
1. **Audio:** Todos los stems son `.ogg` (OGG/Vorbis) de **12s exactos** (4 compases a **80 BPM**, 4/4, progresión **Am–F–C–G**). Reproducción obligatoria en **Sample mode** (prohibido Stream).
2. **Web Export:** Single-threaded (sin threads, sin COOP/COEP). Peso total build `< 15 MB`.
3. **Sin Game Over:** Timer de 10s en sala → si vence, elige 1 card al azar sin penalizar.
4. **Cero código fuera de alcance:** Solo 3 estudios (`garage`, `club`, `studio_pro`), 3 géneros (`rock`, `jazz`, `electronic`), 20 piezas, 3 mecánicas (`Pieza Rota`, `Mezcla`, `Ruido de Fondo`), Niveles 1–10 y Replay link. NO implementar Encore, Ghost Run, Supabase, Concierto Semanal ni export WAV/MP4.

## Fases
- **Fase 1 (`docs/FASE-1.md`):** Datos (`pieces.json`, `studios.json`), RNG por seed, fórmula de puntaje, progresión 1–10 y persistencia (`user://` + `localStorage`).
- **Fase 2 (`docs/FASE-2.md`):** Generador de stems `.ogg` placeholder (80 BPM / 12s) y `AudioDirector` sincronizado por capas.
- **Fase 3 (`docs/FASE-3.md`):** Escenas y UI Portrait 9:16 (Onboarding, Pre-Run, In-Run, Sala de Mezcla, Post-Run, Colección).
- **Fase 4 (`docs/FASE-4.md`):** `WebBridge` (`JavaScriptBridge`), serialización de Replay (`?replay=`) y Web Export `< 15 MB` hacia `../mansion-instrumental/public/studio-run/game/`.
- **Fase 5 (`mansion-instrumental/docs/FASE-5-INTEGRACION.md`):** Ruta `/studio-run` en Next.js, cupones fijos en el store, listener del bridge y reproductor Replay con Web Audio API.