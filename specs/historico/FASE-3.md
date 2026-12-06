# FASE 3 — Core Loop y UI Portrait 9:16

## Objetivo
Construir todas las pantallas jugables del MVP en diseño vertical `720x1280` con estética estudio oscuro (`#0F1115`, `#181B20`, `#F59E0B`).

## Tareas
1. Crear `scripts/ui/ThemeFactory.gd` (paleta y estilos `StyleBoxFlat` consistentes: bordes por rareza Gris/Azul/Morado/Ámbar-Oro, botones táctiles grandes).
2. Crear escena `scenes/Main.tscn` (gestor de vistas con transiciones rápidas `< 0.25s`):
   - **Onboarding (solo si `!onboardingCompleted`):** 3 salas guiadas sin timer punitivo, 2 opciones por sala, al final suena la mezcla y marca `onboardingCompleted = true`.
   - **Home / Pre-Run:** Nivel de músico + barra XP, puntaje total acumulado, selector de los 3 estudios (mostrando candado y puntaje faltante si está bloqueado), botones `[Jugar]`, `[Colección]`.
   - **In-Run:**
     - Barra superior tipo mesa de mezcla con las capas activas (`bass`, `rhythm`, `lead`, `arpeggio`, `fx`), indicador de `Ruido de Fondo` (si sala >= 4) y barra de **timer 10s** (auto-elige 1 card aleatoria al llegar a 0).
     - Área central con 3 o 4 cards (`PieceCard.tscn`): icono/color, nombre, género, capa, rareza, badge `ROTA (+50%)` si aplica. Tocar la card reproduce preview de 2s; botón/doble-tap `[Elegir]` la añade al set.
     - **Sala de Mezcla (solo `studio_pro`, 1x por run):** permite reordenar o reemplazar 1 pieza ya elegida por una nueva del pool antes de continuar.
   - **Ensayo General + Post-Run:** Reproduce el loop de 12s completo, muestra desglose exacto de puntaje (`Base`, `Fusión`, `Rareza`, `Ruido`, `Penalización`, `Total`), XP ganada, piezas nuevas, cupón desbloqueado (si aplica) y botones `[Otra Run]`, `[Compartir Canción]`, `[Colección]`.
   - **Colección:** Grid de las 20 piezas (`X/20`), silueta si está bloqueada; si está desbloqueada muestra botón `[Ver en tienda]` (si `productSlug != null`).
3. Añadir haptic ligero en móvil (`Input.vibrate_handheld`) al seleccionar pieza según rareza.

## Criterio de Hecho
- Se puede jugar de principio a fin (Onboarding → Garage → Club → Estudio Pro → Post-Run → Colección) en el editor Godot sin errores ni bloqueos.