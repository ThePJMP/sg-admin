# Plan UX para líderes poco técnicos

Origen: auditoría del 2026-10-31. Estado en `docs/UX_ANALISIS.md`.

## Context
La auditoría concluyó que el motor funciona, pero un líder con poca experiencia en computadoras se abruma: Hoy muestra demasiado, los botones de la lista son pequeños, las alertas en Hoy no ofrecen la acción siguiente, no hay guía de primer uso. Principio rector (ya en `docs/UX_ANALISIS.md`): *herramienta que ayuda a cuidar a la gente, no una base de datos que exija trabajo*.

Al leer el repo para este plan corregí tres puntos de la auditoría:
- **#3 (alertas):** la pantalla `/alerts` **ya** tiene WhatsApp que registra el contacto, con «Deshacer» (`alerts_components.ex:340-385`, hook `.LogWhatsappContact`). Lo que falta es que las filas de la tarjeta de **Hoy** (`home_metrics_components.ex:274-314`) solo navegan al perfil.
- **#5 (menú):** «Tomar asistencia» (escritorio) vs «Asistencia» (móvil) es una decisión tomada (`UX_ANALISIS.md` #3). Queda solo comprobar el acceso móvil a «Seguimiento de nuevos» (hoy solo botón en Gente, `UX_ANALISIS.md` #5 «Parcial»).
- **#7 (onboarding):** `OnboardingLive` es solo «Completa tu perfil»; confirma el pendiente #11 de `UX_ANALISIS.md`.

Decisiones del usuario: dos commits al inicio; rediseño de Hoy **moderado**.

## Seguimiento
Este checklist se va marcando aquí; al cerrar cada fase también se actualiza la tabla de estado de `docs/UX_ANALISIS.md`. Cada ítem se marca cuando su verificación pasa.

## Checklist

### Fase 0 — Preparación
- [x] 0.1 Commit 1: trabajo de varios líderes (fusión sublíder, `label`, `responsible?`, `Roles`, migración, tests, seeds). Excluye los archivos de entorno.
- [x] 0.2 Commit 2 `chore`: `config/dev.exs`, `lib/sg_admin_web/endpoint.ex` (plug Tidewave), `mix.exs`, `mix.lock`. `.claude/settings.local.json` queda **fuera** (configuración local).
- [x] 0.3 Crear `docs/PLAN_UX_LIDERES.md` con este checklist; commit propio.
- Los commits terminan con `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Al preparar cada commit se verifica con `git status` que no se cuelen archivos ajenos (el repo tiene archivos sin formatear; no correr `mix format` global).

### Fase 1 — Lo que frena a un líder nuevo (hallazgos 1, 2, 3)
- [x] 1.1 **Hoy moderado** *(hecho; «Mi actividad reciente» se repliega en un `<details>` en vez de quitarse: es el único sitio donde un colíder ve las visitas hechas con él; tareas: 3 visibles y «Ver N más»)* (`home_live.ex:218-262`, `home_components.ex`, `home_metrics_components.ex`)
  - Botón grande «Pasar lista de esta semana» arriba (reusar `cta_path/1` de `home_live.ex`; ya existe `HomeComponents.controls`).
  - Alertas y Pendientes recortados a 3 cada uno, con «Ver todas →».
  - Quitar `my_activities_card` de Hoy; esa actividad ya se ve en el perfil de cada persona (`ProfileLive`). Quitar también `assign_my_activities` si queda sin uso (grep antes de borrar).
  - Métricas solo para quien lidera una red (la lógica `leads_network?` ya existe).
  - Test: ampliar `test/sg_admin_web/live/home_live_test.exs` (botón presente; máx. 3 alertas; sin tarjeta de actividad reciente; líder de red sigue viendo métricas).
- [x] 1.2 **Botones de la lista de asistencia más grandes** *(corrección: en móvil ya medían 44 px; lo pequeño era el texto `text-xs` y los botones de escritorio `min-h-8`. Ahora `text-sm`, `min-h-9` y el enlace «cambiar motivo» en `text-sm`. Falta validar en teléfono real)* (`attendance_components.ex:16, 359-368, 262-274`)
  - `@roster_btn`: `min-h-11` y `text-sm`/`text-base` en móvil; estado con color **y** palabra.
  - Subir los `text-[10px]/[11px]/text-xs` que llevan información (no los decorativos) en esa pantalla.
  - Test: `attendance_live_test.exs` existente sigue pasando; añadir aserción de que los botones de estado traen el texto «Presente»/«Ausente».
  - Verificación visual: en un teléfono o emulador a 360 px (lo pide `UX_ANALISIS.md`: tamaños de toque pendientes de validar en dispositivo real).
- [x] 1.3 **Alertas de Hoy accionables** *(hecho: botones WhatsApp y Llamar de 44 px que registran el contacto; «Contactado · Deshacer»; el hook `.LogContact` vive en `home_metrics_components.ex`, separado del de `/alerts` y de perfil — 3 usos, extraer a un componente común queda como deuda opcional)* (`home_metrics_components.ex:274-314`)
  - Cada fila: dos botones grandes «WhatsApp» y «Llamar» (`tel:`), reusando `ContactLinks.whatsapp/3` y el hook `.LogWhatsappContact` de `alerts_components.ex`. Para no duplicar el hook, extraerlo a un componente compartido solo si ya hay dos usos reales.
  - Tras contactar, ocultar la fila / mostrar «Contactado · Deshacer» igual que en `/alerts`.
  - Test: `home_live_test.exs` — click en WhatsApp registra la actividad (`FollowUp.log_activity`, como en `profile_live.ex` `log-contact`).

### Fase 2 — Menos fricción al registrar (hallazgos 4, 6)
- [ ] 2.1 **Registrar contacto en un toque** (`profile_live.ex:50-110`, `profile_components.ex` formulario de nota)
  - Tres botones: «Le escribí», «Lo llamé», «Lo visité» → `FollowUp.log_activity` con fecha de hoy y sin texto.
  - «Agregar detalle» pliega nota/tarea con fecha/participantes (lo que hoy es el formulario).
  - Revisar primero el formulario real en el navegador (no se vio en la auditoría) y ajustar.
  - Test: `profile_live` — un toque crea la actividad del tipo correcto; el formulario completo sigue funcionando.
- [ ] 2.2 **Anti doble toque**: `phx-disable-with="Guardando…"` en botones de envío y en acciones que crean (`create_meeting_for_week` en `attendance_components.ex:192, 213`, añadir personas, guardar nota, registrar decisión en `capture_live.ex`). Hoy hay 0 usos en `lib/sg_admin_web`.
  - Test: render comprueba el atributo en los botones clave; revisar con grep que ningún `type="submit"` de líderes quede sin él.

### Fase 3 — Orientar al líder nuevo (hallazgos 5, 7)
- [ ] 3.1 **Acceso móvil a «Seguimiento de nuevos»**: primero comprobar en el navegador si el menú inferior (`layouts.ex:220-258`, 4 ítems) deja llegar; si no, tarjeta «Nuevos por seguir (N)» en Hoy solo para quien tenga seguimientos abiertos (cierra el «Parcial» #5 de `UX_ANALISIS.md`). No añadir un 5.º ítem al menú inferior.
- [ ] 3.2 **Primer uso guiado**: tras completar el perfil, una guía de 3 pantallas (qué verás en Hoy → cómo marcar → listo) con «Omitir»; se muestra una vez. Requiere un indicador persistido (p. ej. `Profile.onboarded_at`), con migración y test en `onboarding_live_test.exs`. Texto sencillo, sin jerga.
- [ ] 3.3 **Ocultar por rol** lo que no usa un líder de un solo grupo (filtros de red/coordinación en Gente y Hoy); mostrar solo lo de su rol en vez de deshabilitado. Revisar `people_live.ex` y `home_live.ex`.

### Fase 4 — Mejoras de segundo orden (hallazgos 8, 9, 10 + pendientes #9/#10/#11 de `UX_ANALISIS.md`)
- [ ] 4.1 **Mensaje de cierre** al terminar la lista («Listo. 9 de 12 presentes») en `attendance_live.ex`.
- [ ] 4.2 **Recordatorio semanal con un solo enlace a «Pasar lista»**: el digest de tareas por correo ya existe (Etapa 9d); extenderlo/añadir un correo corto reusando `SgAdmin.Mailer`. Requiere que el mailer de producción esté configurado (`RESEND_API_KEY`, `MAIL_FROM_ADDRESS`).
- [ ] 4.3 **Conexión inestable en captura** (`handoff_ux_sugerencias.md` §6): indicador «guardando… / sin conexión» y reintento en `set_status`/`pick_reason`. Es la pieza más grande; evaluar costo antes de comprometerse.

## Orden y alcance
- Hacer **Fase 0 → 1 → 2 → 3**; la Fase 4 es opcional y se decide al terminar la 3.
- Un commit por ítem (o por fase pequeña), con `mix test` completo en verde antes de cada uno.
- Al terminar cada fase: marcar el checklist, actualizar `docs/UX_ANALISIS.md`.

## Verificación (toda fase)
- `mix test` completo y `mix compile --warnings-as-errors`.
- `mix format` **solo** sobre los archivos tocados (hay archivos con formato pendiente ajenos al cambio).
- Revisión visual en `http://localhost:4000` con `browser_eval` a ancho móvil (≈ 360 px) para Hoy, lista de asistencia y perfil. Los cambios de estilo no se validan con `browser_eval`; los de flujo (toque → actividad registrada) sí.
- Lo ideal, y lo más valioso según `UX_ANALISIS.md`: probar con 3–5 líderes reales usando `docs/GUION_PRUEBA_USABILIDAD.md` antes de la Fase 4.

## Archivos críticos
`lib/sg_admin_web/live/home_live.ex`, `lib/sg_admin_web/components/home_components.ex`, `home_metrics_components.ex`, `attendance_components.ex`, `alerts_components.ex`, `layouts.ex`, `lib/sg_admin_web/live/profile_live.ex`, `onboarding_live.ex`, `lib/sg_admin_web/contact_links.ex`; tests en `test/sg_admin_web/live/`.

## No cubierto / riesgos
- Nada se validó en pantalla real; tamaños y densidad pueden pedir ajustes tras verlos en un teléfono.
- 3.2 y 4.2 tocan datos/infraestructura (migración, correo en producción); confirmar antes de empezar.
- Quitar «actividad reciente» de Hoy cambia un comportamiento que ya existe (`my_activities`); si algún líder la usa, se pierde ese atajo.
