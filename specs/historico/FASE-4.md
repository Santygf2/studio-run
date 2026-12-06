# FASE 4 — Bridge Web, Replay Payload y Export < 15 MB

## Objetivo
Conectar Godot con el navegador/Next.js mediante `JavaScriptBridge`, generar el payload de Replay y configurar el export Web single-threaded `< 15 MB`.

## Tareas
1. Crear `scripts/core/ReplayCodec.gd`:
   - Serializa `{ v: 1, seed, studioId, picks: [{ id, b? }] }` a JSON compacto + Base64URL (`+`->`-`, `/`->`_`, sin `=`) para generar el parámetro `?replay=...`.
2. Crear Autoload `scripts/autoload/WebBridge.gd`:
   - En Web (`OS.has_feature("web")`), usa `JavaScriptBridge.eval(...)` para enviar `window.parent.postMessage(...)` (y `window.postMessage` si no está en iframe) con origen `window.location.origin`:
     - `open_product(slug)` → `{ type: "STUDIO_RUN_OPEN_PRODUCT", slug }`
     - `notify_coupon(code)` → `{ type: "STUDIO_RUN_COUPON_UNLOCKED", code }`
     - `share_replay(replay_param)` → `{ type: "STUDIO_RUN_SHARE_REPLAY", replayParam }` (y fallback local de copiar en nativo).
   - Conectar estos métodos en `PostRun` (compartir + cupón) y `Collection` (`Ver en tienda`).
3. Configurar `export_presets.cfg` para preset `"Web"`:
   - `variant/threads_enabled=false` (Single-threaded obligatorio).
   - `export_path="../mansion-instrumental/public/studio-run/game/index.html"`.
   - Excluir archivos fuente innecesarios (`docs/`, `tools/`) del `.pck`.
4. Ejecutar export Web por CLI (`godot --headless --export-release "Web"`) y verificar que la carpeta `../mansion-instrumental/public/studio-run/game/` pese **< 15 MB** en total.

## Criterio de Hecho
- El export Web existe en `../mansion-instrumental/public/studio-run/game/`, pesa `< 15 MB`, arranca en navegador local sin headers COOP/COEP y emite los `postMessage` esperados.