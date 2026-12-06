# 01 — Roadmap y Estado Actual (`Studio Run: Overdrive 3D`)

---

## 1. Hecho (Consolidado)

Resumen de los hitos ya implementados y verificables en el repositorio:

- **Núcleo Lógico y Persistencia (`SaveManager.gd`, `GameState.gd`, `SeedRng.gd`):**
  - Progresión de jugador (Niveles 1–10, XP, Coins), stats RPG por guitarra (`style`, `sound`, `ease`, `precision`), registro de mejores estrellas (`song_stars`) y desbloqueo de los 3 cupones fijos (`STUDIO-RARE-10`, `STUDIO-LEGEND-15`, `STUDIO-HALF-20`).
  - Guardado dual v3 (`user://save.json` en nativo y `localStorage["mansion-instrumental:studio-run:v1"]` en Web).
- **Pipeline de Canciones Reales y Audio Dual (`tools/build_real_songs.py`, `AudioDirector.gd`):**
  - Procesamiento automático de 6 canciones reales desde `raw_songs/` hacia 12 archivos `.ogg` (`_full.ogg` hasta 300 s y `_short.ogg` de ~65 s) y 48 beatmaps (`easy`, `normal`, `hard`, `expert`).
  - Reproducción Web single-threaded mediante `HTMLAudioElement` (`JavaScriptBridge`) sin bloquear el hilo principal, y streaming nativo en Desktop.
- **Motor Overdrive 3D y Vistas Panorámicas (`1280x720`):**
  - Escenario 3D procedural (`Stage3D.tscn`, `FretboardStage3D.gd`, `Stage3DController.gd`) compatible con WebGL 2 (`CPUParticles3D`, materiales aditivos, láseres, amplis reactivos).
  - Flujo completo: `HangarView.gd` (selector de guitarra, setlist, dificultades y modos) -> `FretboardView.gd` (4 carriles `A/S/J/K`, conteo `3-2-1-¡ROCK!`, sustains, Overdrive `x8`) -> `PostRunView.gd` (estrellas vectoriales `VectorStar.gd`, rango, desglose, `Shockwave.gd`).
- **Integración Web y Export (`WebBridge.gd`, `ReplayCodec.gd`, `export_presets.cfg`):**
  - Contrato `postMessage` (`STUDIO_RUN_OPEN_PRODUCT`, `STUDIO_RUN_COUPON_UNLOCKED`, `STUDIO_RUN_SHARE_REPLAY`), tokens Base64URL `v: 1` y export Web single-threaded `< 15 MB` gzip hacia `../mansion_instrumental/public/studio-run/game/index.html`.

---

## 2. Pendiente (Backlog Spec-First)

Los siguientes módulos se diseñarán e implementarán uno a uno bajo especificaciones individuales (`specs/02-...`, `specs/03-...`, etc.):

### `02-armeria-y-pulido-3d` — Armería Interna, Perks, Pulido 3D y Feedback (Prioridad Alta)
- **Desbloqueo total de setlist:** Todas las 6 canciones y sus 4 dificultades (`easy`, `normal`, `hard`, `expert`) disponibles desde el inicio sin candados ni costo de desbloqueo.
- **Armería Interna en `data/pieces.json`:** Ampliar el catálogo con guitarras exóticas (Flying V, Explorer, Warlock, Double-Neck, Cyber-Carbon, modelos icónicos) comprables con `Coins` dentro del juego. Conservar `productSlug` como puente opcional secundario, eliminando botones invasivos de compra externa en cada guitarra.
- **Perks pasivos tangibles en pista:** Cada guitarra otorgará efectos reales en `FretboardView.gd` / `GameState.gd` (multiplicador de `Coins` `+10%` a `+25%`, multiplicador de XP/Score, ventana `PERFECT`/`GOOD` más amplia, carga o duración extra de Overdrive `+1s` a `+2.5s`, escudo de `Crowd Meter` ante `MISS`).
- **Pulido 3D y Gameplay:** Sustains con cuerpo visual más grueso y legible, feedback visual/sonoro claro al fallar notas o pulsar carriles vacíos, y retrocompatibilidad opcional de `"mode"` en `ReplayCodec.gd`.

### `03-controles-tactiles-y-android` — Experiencia Móvil y Export Android
- Refinar zonas táctiles multi-touch en `FretboardView.gd` para pantallas móviles (carriles `A/S/J/K` y activación táctil de Overdrive).
- Ajustar escalado de HUD y legibilidad en resoluciones móviles.
- Configurar preset de exportación Android en `export_presets.cfg` y validar rendimiento en dispositivo.

### `04-supabase-cloud-sync` — Integración HTTP REST con Supabase (`studio_run`)
- Conectar Godot vía `HTTPRequest` nativo con Supabase Auth y PostgREST (compartiendo proyecto con `mansion_instrumental`, aislado en el esquema `studio_run`).
- Mantener `SaveManager.gd` (`localStorage` / `user://save.json`) como **modo invitado y caché offline**, sincronizando progreso (`xp`, `level`, `coins`, guitarras desbloqueadas, `song_scores` por `songId + mode + difficulty`, cupones) al iniciar sesión.
- Habilitar leaderboards globales por canción, modo y dificultad.

### `05-limpieza-legacy` — Retiro Seguro de Código Obsoleto
- Eliminar o archivar definitivamente `data/studios.json`, `scenes/Boot.tscn`, `HomeView.gd`, `CollectionView.gd` y los tests `test_fase1..3c.gd` / `test_rhythm_core.gd` una vez verificada la estabilidad de los hitos anteriores.
