# 00 — Arquitectura Técnica Viva (`Studio Run: Overdrive 3D`)

> **Última actualización:** Auditoría inicial Spec-Driven Development.

---

## 1. Objetivo del Producto

**Studio Run: Overdrive 3D** es un juego de ritmo estilo *Guitar Flash* en 3D (Godot 4.3 LTS, `1280x720`) integrado como experiencia interactiva dentro de la tienda **Mansión Instrumental** (`../mansion_instrumental/`, ruta `/studio-run`).

- **Propósito:** Ofrecer un juego musical completo con escenario 3D procedural, 6 canciones clásicas de rock/metal en modos `_full` (hasta 5 min) y `_short` (~65 s), armería interna de 10 guitarras exóticas comprables con `Coins` como colección visual épica (con campo `perk` preparado para habilidades en Fase 3), y un puente secundario hacia la tienda mediante cupones fijos (`STUDIO-RARE-10`, `STUDIO-LEGEND-15`, `STUDIO-HALF-20`) y enlaces opcionales de producto (`productSlug`).
- **Separación Economía Interna vs. Tienda:** Las guitarras de la armería se adquieren y mejoran con `Coins` ganadas jugando (no con dinero real). La tienda externa de Mansión Instrumental solo se conecta de forma secundaria vía `WebBridge` y cupones de descuento.

---

## 2. Mapa del Repositorio

```text
studio-run/
├── project.godot                  # Godot 4.3 LTS, GL Compatibility, 1280x720, Autoloads, Inputs (A/S/J/K/Space/P)
├── export_presets.cfg             # Preset "Web" single-threaded -> ../mansion_instrumental/public/studio-run/game/index.html
├── .gitignore                     # Ignora .godot/, builds/, export/, raw_songs/
├── GEMINI.md / AGENTS.md          # Reglas operativas para agentes de IA
├── specs/                         # Única fuente de verdad (Spec-Driven Development)
│   ├── 00-arquitectura.md         # Este documento
│   ├── 01-roadmap.md              # Estado actual y backlog por specs
│   └── historico/                 # Documentación histórica archivada del MVP roguelite anterior
├── scenes/
│   ├── Main.tscn                  # Escena principal (orquestador de vistas)
│   ├── Stage3D.tscn               # Escenario 3D de concierto (Stage3DController)
│   └── Boot.tscn                  # Escena de arranque heredada
├── scripts/
│   ├── autoload/
│   │   ├── GameState.gd           # Progresión (XP/Niveles 1-10), Coins, guitarras, stats RPG, récords, cupones
│   │   ├── AudioDirector.gd       # Motor de audio dual (HTMLAudioElement en Web / AudioStreamPlayer en Desktop)
│   │   └── WebBridge.gd           # Comunicación postMessage hacia Next.js y portapapeles/navegador
│   ├── core/
│   │   ├── SaveManager.gd         # Persistencia v3 (user://save.json y localStorage)
│   │   ├── ReplayCodec.gd         # Codificador/decodificador Base64URL para ?replay=
│   │   └── SeedRng.gd             # PRNG determinista por semilla
│   ├── 3d/
│   │   └── Stage3DController.gd   # API de escena sobre FretboardStage3D (menu mode, showcase, gameplay)
│   ├── game/
│   │   └── FretboardStage3D.gd    # Escenario 3D procedural completo (cámara, láseres, amplis, carriles, notas, partículas)
│   └── ui/
│       ├── Main.gd                # Orquestador de vistas (HangarView -> FretboardView -> PostRunView) + Toasts
│       ├── HangarView.gd          # Hub AAA en 3 pestañas: [JUGAR], [ARMERÍA 3D] (modelos .glb) y [PERFIL & PREMIOS]
│       ├── FretboardView.gd       # HUD 2D + SubViewport 3D + lógica de juicio, sustains, combo y Overdrive x8
│       ├── PostRunView.gd         # Pantalla de resultados, estrellas vectoriales, rango, desbloqueos y Replay
│       ├── ThemeFactory.gd        # Paleta neón ultra-saturada (#03040A, #FF0055, #00FF66, #00E5FF, #FFD600) y StyleBoxFlat
│       ├── VectorStar.gd          # Dibujo vectorial de estrellas (sin glifos Unicode)
│       ├── Shockwave.gd           # Efecto visual de onda expansiva en PostRun
│       ├── HomeView.gd            # [LEGACY] Vista heredada del MVP roguelite
│       └── CollectionView.gd      # [LEGACY] Vista heredada del MVP roguelite
├── data/
│   ├── songs.json                 # Catálogo de 6 canciones reales (metadatos, BPM, umbrales de estrellas, modos)
│   ├── pieces.json                # Catálogo de guitarras (armería interna, rareza, stats, productSlug opcional)
│   ├── beatmaps/                  # 48 archivos JSON (<songId>_<full|short>_<easy|normal|hard|expert>.json)
│   └── studios.json               # [LEGACY] Estudios del MVP roguelite anterior
├── assets/
│   ├── audio/songs/               # 12 archivos .ogg (_full.ogg y _short.ogg) para Desktop
│   ├── audio/sfx/                 # studio_noise.ogg, select_common/rare/legendary.ogg, thunder_1..3.wav (truenos reales recortados)
│   └── models/guitars/            # 4 modelos 3D .glb reales optimizados (stratocaster, lespaul, bajo, acustica)
│   └── images/                    # Miniaturas de guitarras/productos
├── tools/
│   ├── build_real_songs.py        # Pipeline Python (ffmpeg + numpy) desde raw_songs/ -> .ogg + beatmaps + songs.json
│   ├── sync_product_images.py     # Sincronización de imágenes desde tienda
│   ├── generate_audio_assets.py   # Generador de SFX/assets de audio
│   ├── test_overdrive_3d.gd       # [ACTIVO] Test headless: Stage3D, canciones, 48 beatmaps, VectorStar, WebBridge
│   ├── test_guitar_flash.gd       # [ACTIVO] Test headless: flujo completo Hangar -> Fretboard -> PostRun
│   ├── test_fase4.gd              # [ACTIVO] Test headless: ReplayCodec, WebBridge y export preset
│   └── test_fase1..3c.gd / test_rhythm_core.gd  # [LEGACY] Tests del MVP roguelite anterior
└── tools/                         # Pipeline de canciones, sincronización y tests headless
```

---

## 3. Flujos Críticos y Contratos

### 3.1 Audio Dual (`AudioDirector.gd`)
- **Desktop:** Usa `AudioStreamPlayer` en modo `PLAYBACK_TYPE_STREAM` (`general/default_playback_type=0`) y un `AudioEffectSpectrumAnalyzer` en el bus Master para alimentar las 4 bandas visuales de los amplificadores.
- **Web (`OS.has_feature("web")`):**
  - El motor Godot **no decodifica** los OGG de canciones ni ejecuta el FFT del `SpectrumAnalyzer` en el hilo principal (evita tirones en Web single-threaded).
  - `AudioDirector` inyecta `window.__studioRunAudioApi` mediante `JavaScriptBridge` y controla un `HTMLAudioElement` apuntando a `/studio-run/audio/songs/<songId>_<mode>.ogg`, respetando un flag explícito `window.__studioRunAudioPaused` para que interacciones en el menú de pausa (como alternar `BRILLO NEÓN`) no reanuden la pista automáticamente.
  - Los truenos en Web (`play_thunder_sfx`) se reproducen por el mismo puente nativo (`playSfx` / `stopSfx` con pool de `HTMLAudioElement`) leyendo `/studio-run/audio/sfx/thunder_1..3.wav` (evitando el mixer WebAudio single-threaded de Godot).
  - El espectro de las 4 bandas se sintetiza de forma determinista usando el reloj de la canción y el BPM (`get_spectrum_bands`).
  - Los archivos `_full.ogg` / `_short.ogg` (`public/studio-run/audio/songs/`) y `thunder_1..3.wav` (`public/studio-run/audio/sfx/`) se sirven como estáticos en `../mansion_instrumental/`.

### 3.2 Gameplay 3D y Juicio (`FretboardView.gd` + `FretboardStage3D.gd`)
- **Escenario 3D:** `FretboardStage3D` se renderiza en un `SubViewport` (cámara cercana `(0, 3.85, 7.35)` estilo *Guitar Flash*, mástil con shader de madera oscura, trastes cromados, receptores hexagonales 3D sobre consola metálica, 2 muros Marshall de 16 conos por lado, luces/láseres desde el fondo sin lentes flotantes, rayos en el cielo y `CPUParticles3D`). Arranca con **`NEÓN: ULTRA` (HDR Glow)** activo por defecto en Web y Desktop, con selector **`NEÓN: NORMAL / ULTRA`** en el menú superior y en Pausa (`P`/`Esc`).
- **Haces de luz y Truenos:** El haz vertical GLSL angosto (`pillar` + `pillar_halo` de halo suave) solo se enciende al acertar una nota correctamente y permanece activo durante toda la nota sostenida. `AudioDirector.play_thunder_sfx()` rota aleatoriamente entre los 3 truenos reales recortados (`thunder_1..3.wav`) cada **50 notas seguidas** y 1 vez al activar Overdrive (`Espacio`).
- **Controles y Flujo:** 4 carriles (`A`, `S`, `J`, `K`) + `Space` (Overdrive) + `P`/`Esc` (Pausa). Conteo inicial `3 · 2 · 1 · ¡ROCK!` (`2.4 s`) y **pausa final de `5.0 s`** (`¡CANCIÓN COMPLETADA!`) antes de abrir `PostRunView`.
- **Balance de Dificultad:**
  - **Overdrive x8:** Requiere `50` aciertos para cargarse (`OVERDRIVE_HITS_TO_FILL = 50.0`), dura `8.0 s`, otorga `+250 Coins` + `+15% Crowd`, y cuando está al 100% tiene **protección de 3 fallos** (`OVERDRIVE_READY_MISS_GRACE = 3`) antes de empezar a descargarse.
  - **3 Estrellas:** Exige puntaje `x2.85` en el 3.er umbral (`x1.35` en el 2.º) y precisión mínima de **`96%`** (`THREE_STAR_MIN_ACCURACY = 0.96`).
  - **Crowd Meter:** Drenaje base acelerado (`MISS_DRAIN = 5.8`, `EMPTY_DRAIN = 6.5`) con multiplicador de racha de fallos consecutivos (`+25%` por fallo seguido hasta `x2.5`).
  - **Sustains:** Rebalanceados en los 48 beatmaps (`~7.9%` Fácil, `~11.5%` Normal, `~17.7%` Difícil, `~20.6%` Experto).
- **Regla visual:** Cero glifos Unicode problemáticos en Web (`★`, `→`); todas las estrellas se dibujan con `VectorStar.gd` y los separadores usan `·`.

### 3.3 Persistencia y Economía (`SaveManager.gd` + `GameState.gd`)
- **Clave Web:** `localStorage["mansion-instrumental:studio-run:v1"]`.
- **Archivo Nativo:** `user://save.json`.
- **Esquema actual (`SAVE_VERSION = 3`):** `version`, `level`, `xp`, `totalScore`, `runsCompleted`, `onboardingCompleted`, `piecesCollected`, `unlockedCoupons`, `coins`, `pieceStats` (`style`, `sound`, `ease`, `precision` de 1 a 10), `unlockedSongs`, `songStars`.
- **Cupones fijos:** `STUDIO-RARE-10` (1.ª `RARE`), `STUDIO-LEGEND-15` (1.ª `LEGENDARY`), `STUDIO-HALF-20` (`>= 6/12` piezas).

### 3.4 Puente Web (`WebBridge.gd`) y Replay (`ReplayCodec.gd`)
- **Mensajes `postMessage` (hacia `window.parent` y `window`, target origin `window.location.origin`):**
  - `STUDIO_RUN_OPEN_PRODUCT`: `{ type, slug }`
  - `STUDIO_RUN_COUPON_UNLOCKED`: `{ type, code }`
  - `STUDIO_RUN_SHARE_REPLAY`: `{ type, replayParam, url }`
- **Token Replay (`ReplayCodec.gd`):** JSON compacto en Base64URL sin padding (`?replay=<token>`).
  - Esquema `v: 1`: `{ v: 1, songId, difficulty, pieceId, score, stars, maxCombo, seed }`.
  - Toda ampliación futura (ej. campo opcional `"mode": "full" | "short"`) debe ser **retrocompatible** con tokens `v: 1` sin ese campo (fallback por defecto `"short"`).

### 3.5 Export Web
- Preset `"Web"` en `export_presets.cfg`:
  - `export_path = "../mansion_instrumental/public/studio-run/game/index.html"`
  - `variant/threads_enabled = false` (sin `SharedArrayBuffer`).
  - Excluye `docs/*, tools/*, *.md, *.py, *.sh, raw_songs/*, assets/audio/songs/backing_*, assets/audio/songs/lead_*`.
  - Peso objetivo del paquete del motor (`index.pck` + `index.wasm` + `index.js`): **< 15 MB comprimido en gzip**.

---

## 4. Deuda Técnica, Mocks y Código Legacy

### Datos Locales / Pendientes de Migración
- **Persistencia 100% local:** Actualmente `GameState.gd` y `SaveManager.gd` guardan todo en `localStorage` / `user://save.json`. En la Fase 3 (`04-supabase-cloud-sync`) se integrará sincronización HTTP REST con **Supabase** usando el esquema unificado **`mansion`**, manteniendo `SaveManager.gd` como modo invitado y caché offline.
- **Armería 3D con Modelos `.glb` Reales:** `data/pieces.json` define 10 guitarras exóticas comprables con `Coins` usando modelos `.glb` reales (`assets/models/guitars/`) con variantes PBR (`StandardMaterial3D` metálico/rim/emisión) y navegación AAA en 3 pestañas (`JUGAR`, `ARMERÍA 3D`, `PERFIL & PREMIOS`). `VectorGuitar.gd` queda fuera del flujo visual activo.

### Código y Documentación Legacy (Candidato a Retiro Futuro)
Los siguientes archivos pertenecen al MVP roguelite 9:16 anterior y **no forman parte del flujo activo de Overdrive 3D** (se conservan temporalmente sin borrar):
- Documentación: `specs/historico/PLAN.md`, `specs/historico/FASE-1.md`..`specs/historico/FASE-4.md`, `specs/historico/FASE-5-INTEGRACION.md`.
- Datos/Escenas/UI: `data/studios.json`, `scenes/Boot.tscn`, `scripts/ui/HomeView.gd`, `scripts/ui/CollectionView.gd`.
- Tests obsoletos: `tools/test_fase1.gd`, `tools/test_fase2.gd`, `tools/test_fase3c.gd`, `tools/test_rhythm_core.gd`.
