# AGENTS.md — Studio Run: Overdrive 3D

Este documento es la fuente de verdad operativa para cualquier agente de IA o desarrollador que trabaje en **Studio Run: Overdrive 3D**.

---

## 1. Identidad y Flujo Obligatorio (Spec-Driven Development)

1. **Leer antes de actuar:** Antes de escribir o modificar una sola línea de código, lee obligatoriamente:
   - `specs/00-arquitectura.md` (estado técnico vivo, contratos y deuda técnica).
   - `specs/01-roadmap.md` (estado actual y backlog ordenado por `spec`).
2. **Trabajo por módulos pequeños:** Implementa una `spec` a la vez (`02-...`, `03-...`, `04-...`). No mezcles características no solicitadas ni refactores globales fuera del alcance de la tarea actual.
3. **Cero alucinaciones:** Verifica rutas, nombres de nodos, señales y claves JSON directamente en los archivos del repositorio antes de usarlos.
4. **No romper contratos activos:** Respeta siempre los contratos documentados en `specs/00-arquitectura.md` (WebBridge, ReplayCodec, SaveManager, AudioDirector y exportación Web).

---

## 2. Stack y Entorno Exacto

- **Motor:** Godot Engine **4.3 LTS** (`GL Compatibility` / WebGL 2).
- **Lenguaje principal:** GDScript (tipado gradual, `Engine.max_fps = 60`).
- **Resolución y Viewport:** `1280x720` (`canvas_items`, aspect `keep`, VSync activo).
- **Export Web:** Single-threaded (`variant/threads_enabled=false`, sin `SharedArrayBuffer`, sin requisito de headers COOP/COEP).
  - Destino del juego: `../mansion_instrumental/public/studio-run/game/index.html`
  - Destino de audios externos: `../mansion_instrumental/public/studio-run/audio/songs/`
  - Límite de peso del paquete del motor (`index.pck` + `index.wasm` + `index.js`): **< 15 MB comprimido en gzip**.
- **Pipeline de audio/beatmaps:** Python 3 con `ffmpeg` y `numpy` (`tools/build_real_songs.py`). Los masters originales en `raw_songs/` están ignorados en `.gitignore`.
- **Integración Web / Backend futuro:** Proyecto hermano Next.js en `../mansion_instrumental/` y Supabase (PostgreSQL/Auth, esquema `studio_run`).

---

## 3. Reglas de Codificación, Idioma y Arquitectura

### Idioma y Commits
- **Código:** Identificadores, nombres de archivos, clases, señales y comentarios técnicos en **inglés** (coherente con los `.gd` existentes).
- **UI y Documentación:** Textos visibles al jugador, `GEMINI.md`, `AGENTS.md` y archivos en `specs/` en **español de Colombia**.
- **Commits:** **Conventional Commits** en inglés (`feat:`, `fix:`, `chore:`, `docs:`, `refactor:`, `perf:`).

### Reglas Críticas e Intocables
1. **Audio Dual (`AudioDirector.gd`):**
   - **Web (`OS.has_feature("web")`):** Prohibido decodificar OGG pesados en Godot o activar `AudioEffectSpectrumAnalyzer` en el hilo principal. Usar streaming nativo vía `HTMLAudioElement` controlado por `JavaScriptBridge` (`window.__studioRunAudioApi`) leyendo archivos estáticos en `/studio-run/audio/songs/<songId>_<mode>.ogg`.
   - **Desktop:** `AudioStreamPlayer` con `PLAYBACK_TYPE_STREAM` (`general/default_playback_type=0` en `project.godot`) y `AudioEffectSpectrumAnalyzer`.
   - **Modos de canción:** `_full.ogg` (hasta 300 s desde el inicio real) y `_short.ogg` (~65 s clímax).
2. **Gráficos 3D y UI WebGL 2:**
   - Usar únicamente `CPUParticles3D` y materiales procedurales/aditivos en `FretboardStage3D.gd` (`GPUParticles3D` no es confiable en WebGL 2 `gl_compatibility`).
   - **Prohibido Unicode problemático en Web:** Nunca usar caracteres como `★` (renderizan como caja `2606` en fuentes Web). Toda estrella o rango debe dibujarse vectorialmente (`VectorStar.gd` o `_draw()`).
3. **Controles y Flujo de Pista:**
   - Carriles fijos: `A` (`lane_0`), `S` (`lane_1`), `J` (`lane_2`), `K` (`lane_3`), Overdrive `Space` (`overdrive`), Pausa `P`/`Esc` (`pause_game`).
   - Conteo inicial obligatorio `3 · 2 · 1 · ¡ROCK!` antes de la primera nota.
4. **Persistencia (`SaveManager.gd`) y Cupones:**
   - Clave `localStorage` inmutable: `"mansion-instrumental:studio-run:v1"` (y `user://save.json` en nativo). El guardado local siempre funciona como **modo invitado y caché offline**.
   - Cupones fijos intocables: `STUDIO-RARE-10`, `STUDIO-LEGEND-15`, `STUDIO-HALF-20`.
5. **Puente Web (`WebBridge.gd`) y Replay (`ReplayCodec.gd`):**
   - Mantener los 3 mensajes `postMessage` con `window.location.origin`: `STUDIO_RUN_OPEN_PRODUCT`, `STUDIO_RUN_COUPON_UNLOCKED`, `STUDIO_RUN_SHARE_REPLAY`.
   - `ReplayCodec.gd` debe mantener retrocompatibilidad con tokens `v: 1` (si se añaden campos opcionales como `"mode"`, usar fallback seguro si faltan).
6. **Seguridad:** Nunca hardcodear credenciales o llaves privadas de Supabase (`service_role`) en GDScript o en el export `.pck`. Solo usar la clave pública (`anon`/`publishable`) cuando se implemente la integración REST.

---

## 4. Verificación Oficial (Tests Headless)

Antes de dar por cerrada cualquier tarea que toque lógica, 3D, UI o export, ejecuta la suite activa oficial en Godot headless:

```powershell
godot --headless --script res://tools/test_overdrive_3d.gd
godot --headless --script res://tools/test_guitar_flash.gd
godot --headless --script res://tools/test_fase4.gd
```

*(Los scripts antiguos `test_fase1.gd`..`test_fase3c.gd` y `test_rhythm_core.gd` pertenecen al MVP roguelite anterior y están marcados como legacy en `specs/00-arquitectura.md`.)*

---

## 5. Protocolo de Mantenimiento

> **Regla obligatoria:** Al finalizar cualquier tarea o `spec`, actualiza obligatoriamente `specs/00-arquitectura.md` y `specs/01-roadmap.md` reflejando los cambios reales en archivos, contratos, datos o estado del backlog.
