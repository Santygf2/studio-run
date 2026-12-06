# FASE 5 — Integración en Mansión Instrumental (Next.js)

## Objetivo
Integrar Studio Run en la ruta `/studio-run`, registrar sus 3 cupones fijos en la tienda y construir el reproductor de Replay con Web Audio API.

## Restricciones del Repo
- TypeScript `strict: true`, `noUncheckedIndexedAccess: true`.
- ESLint `@typescript-eslint/no-explicit-any: "error"` (prohibido `any`).
- Respetar contratos existentes en `docs/CONTRATOS.md` y estética `#0F1115` / `#181B20` / `#F59E0B`.

## Tareas
1. **Cupones fijos en el Store:**
   - Leer el archivo actual de cupones y constantes en `src/data/` y `src/lib/` + `src/types/`.
   - Añadir `STUDIO-RARE-10` (10% dto. categoría guitarras), `STUDIO-LEGEND-15` (15% dto. categoría teclados/pianos) y `STUDIO-HALF-20` (20% dto. todo el catálogo), asegurando compatibilidad con `STORAGE_VERSION` para que aparezcan en navegadores con estado previo.
2. **Manifiesto compartido de piezas (`src/data/studio-run-pieces.ts`):**
   - Tipado estricto con los 20 registros equivalentes a `../studio-run/data/pieces.json` (verificando que cada `productSlug` exista en el catálogo de productos).
3. **Decodificador y Reproductor Replay (`src/lib/studio-run-replay.ts` + `src/components/studio-run/ReplayPlayer.tsx`):**
   - Decodifica y valida `?replay=<base64url>` con fallback seguro ante strings inválidos.
   - Reproductor en **Web Audio API** que carga los stems desde `/studio-run/audio/stems/...` (cacheando buffers en **IndexedDB** `studio-run-audio-cache`), sincroniza el loop de 12s y muestra las piezas usadas con enlaces `<Link href="/productos/[slug]">`.
4. **Página `/studio-run` (`src/app/studio-run/page.tsx` + `src/components/studio-run/StudioRunViewport.tsx`):**
   - Si existe `?replay=...`, renderiza `ReplayPlayer` + botón `"Jugar mi propia run"` (que limpia el query param).
   - Si no, renderiza el iframe `/studio-run/game/index.html` centrado con `aspect-[9/16]`, botón de pantalla completa, y listener `window.addEventListener("message")` validando `event.origin === window.location.origin` para:
     - `STUDIO_RUN_OPEN_PRODUCT` → `router.push('/productos/' + slug)`
     - `STUDIO_RUN_COUPON_UNLOCKED` → toast visual con botón para copiar código
     - `STUDIO_RUN_SHARE_REPLAY` → construye `${origin}/studio-run?replay=${replayParam}` y lo copia (`navigator.clipboard` / `navigator.share`).
5. **Header global:** Añadir enlace discreto `"Studio Run"` hacia `/studio-run`.
6. **Verificación final:** Ejecutar `npm run typecheck`, `npm run lint` y `npm run build`.

## Criterio de Hecho
- `typecheck`, `lint` y `build` pasan con 0 errores; `/studio-run` carga el juego y `/studio-run?replay=...` reproduce la mezcla en ventana incógnito.