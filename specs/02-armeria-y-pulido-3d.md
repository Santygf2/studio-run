# Spec 02 — Armería Exótica y Pulido Overdrive 3D (Web/Desktop 100%)

> **Estado:** Implementada (`Spec-First`).  
> **Alcance:** `FretboardStage3D.gd`, `Stage3DController.gd`, `FretboardView.gd`, `AudioDirector.gd`, `GameState.gd`, `HangarView.gd`, `PostRunView.gd`, `ThemeFactory.gd`, `assets/models/guitars/*.glb`, `data/pieces.json`, `data/songs.json` y tests activos.

---

## 1. Objetivo

Dejar la versión **Web y Desktop al 100%** mediante:
1. Estelas de sustain 3D volumétricas y legibles.
2. Escenario 3D simétrico libre de elementos 2D intrusivos.
3. Feedback visceral de error (`MISS` / pulsación vacía).
4. Setlist 100% desbloqueado desde el primer segundo.
5. Recompensa tangible y espectáculo visual al activar **Overdrive x8**.
6. Armería interna de **10 guitarras exóticas** comprables con **Coins** (colección visual épica con campo `perk` preparado para Fase 3), separando los 3 cupones de Mansión Instrumental en un modal dedicado `"CUPONES TIENDA"`.
7. Optimización específica de renderizado para **WebGL 2 (`OS.has_feature("web")`)** manteniendo 60 FPS fluidos.

---

## 2. Especificación Técnica por Módulo

### 2.1 Estelas de Sustain 3D Gruesas (`FretboardStage3D.gd`)
- **Geometría:** Renderizar cada sustain (`duration > 0.35s`) como una **cinta/tubo volumétrico 3D grueso (~45% del ancho del carril)** (`~0.50` unidades para `LANE_WIDTH = 1.10`).
- **Capas visuales:**
  - **Borde neón brillante exterior** en el color del carril (`ThemeFactory.LANE_COLORS[lane]`).
  - **Núcleo translúcido interior** del color del carril con transparencia balanceada.
  - **Orbe luminoso final** al término de la cola para distinguir con total claridad inicio y fin desde el fondo del mástil.
- **Estado activo:** Mientras el jugador mantenga presionada la tecla (`A`, `S`, `J`, `K`) sobre un sustain en curso, la cinta gruesa pulsa en ancho/intensidad con rayos y chispas continuas (`CPUParticles3D`) en el receptor.

### 2.2 Limpieza del Escenario 3D + Simetría (`FretboardStage3D.gd` + `FretboardView.gd`)
- **Eliminación de clutter:**
  - Eliminar el plano/marco blanco 3D a la izquierda del mástil (`_showcase_root` durante gameplay).
  - Eliminar el sprite/dibujo de guitarra 2D gigante en el HUD izquierdo de `FretboardView.gd`.
- **Simetría de escenario y Muros Marshall 3D:** Dos muros monumentales de amplificadores de concierto (3 niveles de altura, rejillas metálicas, logos dorados y **16 conos grandes por muro** = 32 conos totales) flanqueando el mástil con iluminación lateral (`OmniLight3D`) y consola/puente 3D metálico bajo los 4 receptores biselados `A S J K`.
- **Colores Neón Saturados sobre Negro Abismal:** Fondo `#03040A` + niebla `#050714`, materiales `SHADING_MODE_UNSHADED` / `emission_energy_multiplier = 2.2` para `#FF0055`, `#00FF66`, `#00E5FF` y `#FFD600`, y gemas 3D biseladas con volumen real.

### 2.3 Feedback de Error Visceral (`AudioDirector.gd` + `FretboardStage3D.gd` + `FretboardView.gd`)
- **Audio (`AudioDirector.gd`):**
  - Implementar `play_miss_sfx()` que reproduzca un sonido procedural corto y suave de **cuerda apagada/muteada** a `-9 dB` (generado en memoria con `AudioStreamWAV`, ligero y compatible con Web/Desktop).
- **Cámara, Receptor y Cuerda (`FretboardStage3D.gd` + `FretboardView.gd`):**
  - Al fallar una nota (`MISS`) o presionar una tecla sin nota en ventana:
    1. Llamar a `AudioDirector.play_miss_sfx()`.
    2. Disparar **micro-temblor horizontal de cámara** (`shake`).
    3. Disparar **destello rojo breve** (`#FF1E56`) en el receptor fallado.
    4. Disparar **vibración roja en la cuerda** del carril correspondiente.

### 2.4 Setlist 100% Libre (`GameState.gd` + `data/songs.json` + `HangarView.gd`)
- Las **6 canciones** (`smoke_on_the_water`, `back_in_black`, `sweet_child`, `hotel_california`, `master_of_puppets`, `through_the_fire`) y sus **4 dificultades** (`easy`, `normal`, `hard`, `expert`) en modos `full` y `short` quedan **100% desbloqueadas desde el primer segundo**.
- `GameState.is_song_unlocked()` siempre devuelve `true` para canciones válidas; sin candados ni botones de desbloqueo en `HangarView.gd`.

### 2.5 Overdrive (`Espacio`) con Recompensa Real y Espectáculo Visual (`FretboardView.gd` + `FretboardStage3D.gd`)
- Al activar Overdrive con `Espacio` (o botón táctil):
  - El multiplicador sube a **x8** y duplica las **Coins y XP** ganadas por cada nota acertada durante los `8.0 s` activos.
  - Otorga un **bono instantáneo de +250 Coins** + regeneración inmediata de **`+15% Crowd Meter`**.
  - Desata espectáculo visual en `FretboardStage3D.gd`: **lluvia dorada de partículas/monedas** sobre el mástil, **haces de rayos eléctricos verticales** en los 4 carriles y **cambio de iluminación del escenario a Dorado/Cian**.
  - Muestra en `FretboardView.gd` el cartel holográfico animado **`"¡OVERDRIVE x8! +250 COINS"`**.

### 2.6 Armería 3D Real (`.glb` + PBR) y Navegación AAA en 3 Pestañas (`data/pieces.json` + `HangarView.gd` + `PostRunView.gd`)
- **Modelos `.glb` Reales (`assets/models/guitars/`):** Se integran 4 modelos `.glb` reales optimizados (`stratocaster.glb`, `lespaul.glb`, `bajo.glb`, `acustica.glb`) con variantes PBR (`StandardMaterial3D` metálico, `roughness`, `rim_enabled`, emisión) para representar las **10 guitarras exóticas** en rotación 3D real bajo reflectores. Se elimina por completo `VectorGuitar.gd` del flujo visual.
- **Navegación AAA en 3 Pestañas (`HangarView.gd`):**
  1. **`[ JUGAR ]`:** Setlist de las 6 canciones legendarias, selector `MODO COMPLETO` vs `MODO RÁPIDO`, selector `FÁCIL / NORMAL / DIFÍCIL / EXPERTO`, récords y botón `¡TOCAR AHORA!`.
  2. **`[ ARMERÍA 3D ]`:** Escenario 3D limpio (`enter_armory()`) con la guitarra `.glb` gigante girando en el centro-izquierda, carrusel inferior de 10 guitarras y mejoras/compras con `Coins`.
  3. **`[ PERFIL & PREMIOS ]`:** Nivel, rango, XP, estadísticas, los 3 cupones de Mansión Instrumental y tarjeta preparada para el próximo login con Supabase (`esquema mansion`).

### 2.7 Calidad Neón ULTRA por Defecto, Truenos Reales y Balance Final
- **Brillo Neón (`GameState.ultra_neon_glow`):** Arranca en **`ULTRA`** (`glow_enabled = true`, `glow_intensity = 1.55`, `glow_bloom = 0.38`, `scaling_3d_scale = 0.85` en Web) para que Web se vea igual a Godot Desktop, con selector **`NEÓN: NORMAL / ULTRA`** en barra superior y menú de Pausa + `pillar_halo` (fake bloom ligero) siempre activo.
- **Audio de Truenos Reales:** 3 grabaciones reales recortadas al pico del impacto (`assets/audio/sfx/thunder_1..3.wav`, `3.4 s` c/u) rotadas aleatoriamente cada **50 notas seguidas** y al activar Overdrive (`Espacio`).
- **Balance de Jugabilidad:** Overdrive en `50` aciertos con gracia de `3` fallos al estar cargado; 3 estrellas con precisión `>= 96%` y umbral `x2.85`; Crowd Meter con drenaje acelerado por racha de fallos (`5.8` base hasta `x2.5`); pausa de `5.0 s` (`¡CANCIÓN COMPLETADA!`) antes de abrir `PostRunView`; peso Web final **`11.06 MB` gzip** (`< 15 MB`).

---

## 3. Contratos y Verificación
- **Intocables:** `WebBridge.gd` (`STUDIO_RUN_OPEN_PRODUCT`, `STUDIO_RUN_COUPON_UNLOCKED`, `STUDIO_RUN_SHARE_REPLAY`), `SaveManager.gd` (`mansion-instrumental:studio-run:v1`), `AudioDirector.gd` streaming Web/Desktop y `ReplayCodec.gd` retrocompatible `v: 1`.
- **Verificación requerida:**
  - `godot --headless --import --quit`
  - `godot --headless --script res://tools/test_overdrive_3d.gd`
  - `godot --headless --script res://tools/test_guitar_flash.gd`
  - `godot --headless --script res://tools/test_fase4.gd`
  - Export Web `< 15 MB` gzip hacia `../mansion_instrumental/public/studio-run/game/index.html`.
