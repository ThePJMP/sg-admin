# Análisis UX/UI — SG Admin

Revisión de experto hecha sobre el código (rutas, layout, navegación y pantallas principales), **no** sobre pantallas renderizadas ni con usuarios reales. Todo lo visual (densidad, tamaños de toque, contraste) está pendiente de validar en un teléfono real.

**Principio rector:** el sistema es una herramienta que ayuda al líder a cuidar a su gente, no una base de datos que le exija trabajo extra. Lo urgente (a quién contactar, qué falta) debe ser lo primero que ve y estar a un toque.

## Estado de las mejoras

| # | Mejora | Estado |
|---|---|---|
| 1 | Alertas en la barra inferior móvil | Hecho |
| 2 | "Ver todas →" en la tarjeta de alertas de Hoy | Hecho |
| 3 | Nombres de navegación unificados (escritorio ↔ móvil) | Hecho (Hoy, Gente). Reabierto y resuelto el 2026-11-01: el menú de escritorio, la pestaña móvil, el título de la pantalla y los botones dicen **«Pasar lista»**, igual que el botón principal de Hoy («Lista pasada», «Editar lista»); antes convivían «Pasar lista», «Tomar asistencia» y «Asistencia» |
| 4 | Alertas arriba en Hoy, junto a Pendientes | Hecho |
| 5 | Consolidación visible como acceso de primer nivel | Parcial: botón "Seguimiento de nuevos →" en Gente; falta acceso directo desde Hoy |
| — | Estado "todo al día" | Parcial: mensaje en la tarjeta de alertas |
| 6 | Reducir segmentos de Gente (5 → 3) | Hecho: Todas / Necesitan atención / Líderes; "Sin responsable" y "En seguimiento de nuevos" bajo "Más ▾" |
| 7 | Vocabulario de consolidación en lenguaje del líder (ruta/etapa/caso) | Propuesta en [VOCABULARIO_PROPUESTO.md](VOCABULARIO_PROPUESTO.md), a la espera de aprobación |
| 8 | `/attendance` pregunta el grupo en lugar de elegir el primero | Hecho: redirige solo si hay un único grupo capturable (o uno liderado directamente); si no, muestra la lista. No recuerda el último grupo usado |
| 9 | Contador (badge) de alertas en la navegación | Pendiente: requiere calcular alertas en el hook de montaje; evaluar costo |
| 10 | Tolerancia a conexión inestable en captura | Pendiente (ver `handoff_ux_sugerencias.md` §6) |
| 11 | Onboarding guiado por rol | Pendiente |

## Hallazgos originales

1. **Alertas era inalcanzable en móvil.** Solo estaba en el sidebar de escritorio; la barra inferior no la incluía y la tarjeta de Hoy no enlazaba. Corregido.
2. **Alertas enterradas en "Métricas".** Lo accionable estaba detrás de lo analítico. Corregido: ahora están arriba en Hoy.
3. **Dos jerarquías de navegación** (5 ítems en escritorio, 3 en móvil con agrupación implícita) y etiquetas distintas para lo mismo.
4. **Lenguaje de sistema** visible al líder: consolidación, ruta, etapa, caso, proponer cierre, cierre por excepción.
5. **`/attendance` elegía el primer grupo con evento** del subárbol ([attendance_entry_live.ex](../lib/sg_admin_web/live/attendance_entry_live.ex)); un líder de red podía aterrizar en un grupo que no esperaba. Corregido: ahora ofrece una lista cuando hay varios.
6. **Perfil sobrecargado** (editar, notas/tareas, hogar, responsable, consentimiento): riesgo de que registrar un contacto requiera demasiados pasos.
7. **Dos dashboards** (grupo y evento) con enlaces cruzados: no es obvio cuál usar.
8. **Letra pequeña** (`text-[11px]`, `text-[13px]` en muchos lugares): problema para usuarios mayores.

## Lo que falta fuera del código

- Prueba de uso con 3–5 líderes reales (lo más valioso).
- Métricas de adopción: líderes que capturan cada semana; alertas con contacto registrado.
- Estados vacíos, errores y modo sin conexión documentados por flujo.
- Guía de una página por rol (líder de célula, líder de red, admin).
- Confirmar que el correo (digest de tareas) funciona en producción con el mailer real.

## Casos de uso

Los 20 flujos están documentados en [casos_de_uso/](casos_de_uso/README.md). Al documentarlos salió una brecha: `/admin/users` muestra usuarios suspendidos pero no permite suspender ni reactivar (F18).
