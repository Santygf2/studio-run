# 01 — Roadmap y Estado Actual (`Studio Run: Overdrive 3D`)

---

## 1. Hecho (Consolidado)

Resumen de los hitos ya implementados y verificables en el repositorio:

- **Núcleo Lógico y Persistencia (`SaveManager.gd`, `GameState.gd`, `SeedRng.gd`):**
  - Progresión de jugador (Niveles 1–10, XP, Coins), stats RPG por guitarra (`style`, `sound`, `ease`, `precision`), registro de mejores estrellas (`song_stars`) y desbloqueo de los 3 cupones fijos (`STUDIO-RARE-10`, `STUDIO-LEGEND-15`, `STUDIO-HALF-20`).
  - Guardado dual v3 (`user://save.json` en nativo y `localStorage["mansion-instrumental:studio-run:v1"]` en Web).
- **Pipeline de Canciones Reales y Audio Dual (`tools/build_real_songs.py`, `AudioDirector.gd`):**
  - Procesamiento automático de 6 canciones reales desde `raw_songs/` hacia 12 archivos `.ogg` (`_full.ogg` hasta 300 s y `_short.ogg` de ~65 s) y 48 beatmaps (`easy`, `normal`, `hard`, `expert`).
  - Reproducción Web single-threaded mediante `HTMLAudioElement` (`JavaScriptBridge`) sin bloquear el hilo principal (incluidos truenos nativos `/studio-run/audio/sfx/thunder_1..3.wav` y bloqueo de auto-resume durante pausa), y streaming nativo en Desktop.
- **Motor Overdrive 3D y Vistas Panorámicas (`1280x720`):**
  - Escenario 3D procedural (`Stage3D.tscn`, `FretboardStage3D.gd`, `Stage3DController.gd`) compatible con WebGL 2 (`CPUParticles3D`, materiales aditivos, láseres, amplis reactivos).
  - Flujo completo: `HangarView.gd` (selector de guitarra, setlist, dificultades y modos) -> `FretboardView.gd` (4 carriles `A/S/J/K`, conteo `3-2-1-¡ROCK!`, sustains, Overdrive `x8`) -> `PostRunView.gd` (estrellas vectoriales `VectorStar.gd`, rango, desglose, `Shockwave.gd`).
- **Integración Web y Export (`WebBridge.gd`, `ReplayCodec.gd`, `export_presets.cfg`):**
  - Contrato `postMessage` (`STUDIO_RUN_OPEN_PRODUCT`, `STUDIO_RUN_COUPON_UNLOCKED`, `STUDIO_RUN_SHARE_REPLAY`), tokens Base64URL `v: 1` y export Web single-threaded `< 15 MB` gzip hacia `../mansion_instrumental/public/studio-run/game/index.html`.

---

## 2. Pendiente (Backlog Spec-First)

Los siguientes módulos se diseñarán e implementarán de forma secuencial bajo especificaciones individuales (`specs/02-...`, `specs/03-...`, etc.):

1. **`02-armeria-y-pulido-3d`** — Dejar la versión Web/Desktop al 100% ahora (Prioridad Inmediata).
2. **`03-controles-tactiles-y-android`** — Adaptación táctil y build descargable móvil/Android.
3. **`04-supabase-cloud-sync`** — Conexión con Supabase (esquema `mansion`) para login unificado y descuentos progresivos.
4. **`05-limpieza-legacy`** — Retiro seguro de código obsoleto.

### `02-armeria-y-pulido-3d` — Versión Web/Desktop 100%: Armería 3D Real (.glb) y Pulido AAA (Implementada)
- **Setlist 100% libre:** Todas las 6 canciones y sus 4 dificultades (`easy`, `normal`, `hard`, `expert`) en modos `full` y `short` disponibles desde el primer segundo.
- **Armería Interna de 10 Guitarras Exóticas 3D (`data/pieces.json` + `assets/models/guitars/*.glb`):** Modelos 3D `.glb` reales (`stratocaster.glb`, `lespaul.glb`, `bajo.glb`, `acustica.glb`) con variantes de materiales PBR (`metallic`, `roughness`, `rim_enabled`) girando en escenario 3D iluminado, comprables con `Coins` (`0` la inicial, `350` a `5500` las demás), eliminando `VectorGuitar.gd` del flujo visual.
- **UI AAA en 3 Pestañas (`HangarView.gd`):** Navegación superior dedicada en `[ JUGAR ]`, `[ ARMERÍA 3D ]` y `[ PERFIL & PREMIOS ]` (con tarjeta preparada para Supabase esquema `mansion`).
- **Escenario 3D y Neón Saturado (`FretboardStage3D.gd`):** Fondo negro abismal (`#03040A`), niebla (`#050714`), colores neón `unshaded` (`#FF0055`, `#00FF66`, `#00E5FF`, `#FFD600`), dos muros monumentales de amplificadores (16 conos grandes por muro), consola/puente 3D bajo los receptores `A S J K` y gemas 3D biseladas con estelas de sustain volumétricas.

### `03-controles-tactiles-y-android` — Adaptación Táctil y Build Descargable Móvil/Android
- Refinar zonas táctiles multi-touch en `FretboardView.gd` para pantallas móviles (carriles `A/S/J/K` y activación táctil de Overdrive).
- Ajustar escalado de HUD y legibilidad en resoluciones móviles.
- Configurar preset de exportación Android en `export_presets.cfg` y validar rendimiento en dispositivo.

### `04-supabase-cloud-sync` — Conexión con Supabase (Esquema `mansion`)
- Conectar Godot vía `HTTPRequest` nativo con Supabase Auth y PostgREST usando el esquema individual **`mansion`** compartido entre la tienda y Studio Run (inicio de sesión opcional, nivel, XP, guitarras desbloqueadas, récords por `songId + mode + difficulty` y beneficios/descuentos progresivos cruzados).
- Mantener `SaveManager.gd` (`localStorage` / `user://save.json`) como **modo invitado y caché offline**.
- Habilitar leaderboards globales y habilidades especiales de las guitarras exóticas.

### `05-limpieza-legacy` — Retiro Seguro de Código Obsoleto
- Eliminar o archivar definitivamente `data/studios.json`, `scenes/Boot.tscn`, `HomeView.gd`, `CollectionView.gd` y los tests `test_fase1..3c.gd` / `test_rhythm_core.gd` una vez verificada la estabilidad de los hitos anteriores.
