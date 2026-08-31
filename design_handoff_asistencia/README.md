# Handoff · Asistencia, panel de red y alertas (Fase 1)

## Qué es esto

Rediseño de la captura de asistencia y del panel de red de **sg-admin**, más una
superficie nueva de **alertas de personas**. El objetivo del rediseño no es
cosmético: hoy el sistema le pide datos al líder y le devuelve poco. Las
pantallas de este handoff invierten eso — el líder entra, ve a quién hay que
contactar y por qué, y de paso captura.

## Sobre los archivos de diseño

Los archivos en `mockups/` son **referencias de diseño hechas en HTML**:
prototipos navegables que muestran layout, jerarquía, copy y comportamiento
esperado. **No son código para copiar.** La tarea es recrearlos en el entorno
del repo — Phoenix LiveView + Ash + los componentes ya existentes en
`lib/sg_admin_web/components/` — siguiendo los patrones establecidos ahí, no
portar HTML.

Los datos dentro de los mockups son ficticios y están hardcodeados para poder
navegar los estados. Los nombres de campo que aparecen en el código de los
mockups (`statuses`, `absence_reason`, `pctByEvent`) están elegidos para
mapear contra el dominio real; ver la tabla de mapeo más abajo.

## Fidelidad

**Alta (hifi)** para lo que está dibujado. Colores, tipografía, escalas y
estados están definidos y deben respetarse. Lo que sí debe adaptarse:
reemplazar cualquier marcado del mockup por los componentes del repo cuando
exista uno equivalente (tablas, botones, inputs), manteniendo los valores
visuales de esta guía.

**Qué tiene mockup y qué no.** La versión vigente del mockup de escritorio
cubre shell, panel de red (**con** selector de Evento y columna Tipo — ver
§2), captura, detalle de grupo, personas y perfil. La **pantalla de Alertas**
(§3) es la única superficie que puede seguir sin dibujar — verificar contra
la versión vigente antes de construirla en hifi.

> **Ojo con la copia del repo.** El archivo bajo `mockups/` es un *snapshot
> desactualizado*. No incluye el selector de Evento del panel ni la columna
> Tipo, que sí existen en el `CRM Iglesia - Escritorio v2.dc.html` vigente
> del proyecto. Trabajar contra el archivo vigente, no contra `mockups/`, y
> refrescar ese snapshot.

Lo que el prototipo dibuja como "Ausentes dos semanas o más" / "Pide
atención" es un placeholder de la pantalla de Alertas, no su diseño final.

## Archivos

| Archivo | Qué contiene |
| --- | --- |
| `mockups/CRM Iglesia - Escritorio v2.dc.html` | **Snapshot desactualizado.** Referencia principal: shell, panel, captura, detalle de grupo, personas, perfil. La versión vigente del proyecto tiene además el selector de Evento y la columna Tipo del panel; refrescar este archivo |
| `mockups/CRM Iglesia - Fase 1.dc.html` | Versión móvil de la captura y del home del líder (mentor / líder de red) |
| `PLAN.md` | Plan de implementación por etapas, con criterios de aceptación |

Ambos abren directo en el navegador (doble clic). Para navegar entre pantallas
se usa la barra lateral; el conmutador de rol al pie de la barra cambia entre
líder de red y líder de grupo.

## Pantallas

### 1. Shell

Barra lateral fija de 228px sobre fondo `#f8f4f4`, borde derecho 1px
`#d7d3d3`. Marca arriba (cuadro 26×26 en acento con iniciales), navegación al
centro (ítem activo = pastilla blanca con sombra `0 1px 2px rgba(32,30,29,.10)`
y borde interior 1px), identidad + conmutador de rol al pie.

Área de contenido: barra superior de 12px/22px con migaja (12px, `#7d7979`) y
título (20px, 700, `letter-spacing:-0.01em`), controles a la derecha. **La barra
envuelve**: el bloque de título lleva `min-width:0;flex:1 1 260px` y los
controles `flex-wrap:wrap`; los botones de acción llevan `white-space:nowrap`.
Esto es requisito, no detalle — sin eso el CTA se sale del contenedor en
ventanas de ~900px.

### 2. Panel de red

**Controles de la barra superior**, en este orden (barra `12px/22px`):

1. **Evento** — etiqueta 11px + `<select>` nativo de 32px de alto (borde
   `#bab6b6`, radio 7px, texto 13px/600). Las opciones muestran nombre +
   alcance: "Culto dominical · 6 grupos", "Reunión de grupo · 5 grupos". El
   `when` del evento no va aquí (va en la barra de captura).
2. **Periodo** — segmentado de 3 pastillas (6 semanas / 3 meses / 12 meses).
3. **Tomar asistencia** — botón acento, alineado a la derecha.

Solo se muestran en esta pantalla.

Regla central: **todo porcentaje está acotado a un evento**. Al elegir un
evento, la tabla lista solo los grupos cuyo tipo reporta ese evento — no
aparecen los demás con 0. Promediar eventos distintos produce un número que
cambia cuando el admin agrega un evento al tipo de grupo, no cuando la gente
cambia de comportamiento.

- **KPIs**: grilla `repeat(auto-fit,minmax(160px,1fr))`, gap 12px. Etiqueta
  11px `#7d7979` arriba, valor 27px/700 debajo, delta 11px. El primero es la
  asistencia al evento seleccionado en el periodo elegido; el segundo, grupos
  que reportaron esa semana; el tercero, personas en alerta.
- **Cumplimiento de registro**: tabla con Grupo, Líder, Tipo, Promedio, Pres.,
  Aus., Just., Sin marcar, acción. **Tipo** es la 3ª columna, entre Líder y
  Promedio, en texto plano `#605d5d` — sin pastilla (la pastilla se reserva
  para el estado de riesgo). Encabezados 11px/600 `#7d7979`, filas 13px,
  divisores 1px `#eae7e7`. Es la única tarjeta **semanal**: lleva navegación
  propia `‹ 25 ago ›` en su cabecera y no depende del selector de periodo.
  Acción por fila: "Ver" (grupo que ya reportó) o "Marcar" (pendiente, en
  acento tenue).
- **Asistencia por grupo**: barras de 8px, radio 4px, fondo `#eae7e7`; relleno
  `#605d5d`, o acento `#ec3013` bajo 65%. Ordenado desc.
- **Personas en alerta**: resumen y las 4 más graves, con enlace a Alertas.
- **Razones de ausencia**: barras iguales, más la línea de cuántas ausencias
  no tienen motivo.

### 3. Alertas (pantalla nueva)

> **Verificar contra el mockup vigente** (no el snapshot de `mockups/`).
> Si la versión vigente aún no la dibuja, lo que sigue es especificación de
> comportamiento y del motor y necesita una pasada de diseño (escritorio y
> móvil) antes de hifi. El motor (Etapa 5) ya está construido; la pantalla
> es la Etapa 6.

Resuelve el problema que el porcentaje no resuelve: **identificar de inmediato
a quién contactar**. Tres señales separadas, con acciones distintas:

| Señal | Condición | Color | Acción que se muestra |
| --- | --- | --- | --- |
| Se está desconectando | Racha ≥ umbral en **todos** los eventos que le aplican | `#ec3013` | "Llamar esta semana." |
| Se apagó en un evento | Racha ≥ umbral en alguno, pero sigue presente en otro | `#ffc4b8` | "Preguntar qué cambió; puede ser horario." |
| Sin datos | El líder no marcó | `#bab6b6` | "Completar registros" |

Reglas del motor, todas visibles en la interfaz:

1. **Racha, no porcentaje.** El 65% sirve para tendencia y falla para alerta:
   alguien con 60% que vino ayer no necesita llamada; alguien con 80% que lleva
   tres semanas ausente sí.
2. **Contra su propia línea base.** Solo se evalúa un evento si la persona
   asistió alguna vez a ese evento en la ventana. Quien nunca fue al culto no
   "dejó de ir".
3. **Sin dato no cuenta ni corta la racha.** La falta de registro es problema
   del líder; nunca se presenta como ausencia de la persona.
4. **Configurable por la iglesia**, no por el código: umbral de 2/3/4 ausencias
   seguidas y si una justificada corta la racha o cuenta como ausencia. Los dos
   controles están en la cabecera de la pantalla y recalculan en vivo, para que
   la organización calibre viendo el efecto.
5. **El motivo se redacta por evento**: "3 semanas sin Culto dominical, 2
   semanas sin Reunión de grupo". Nunca aplicar el máximo a todos los eventos.
6. **Cierra el ciclo**: cada fila tiene "Registrar contacto", que la marca como
   atendida (fondo `#f8f4f4`, botón a estado neutro). Sin esto la pantalla solo
   señala y el líder no tiene por qué volver.

**Ambos roles la ven.** Líder de red: toda la red. Líder de grupo: solo su
gente, misma pantalla y misma acción.

### 4. Tomar asistencia

Dos columnas: lista de grupos (284px) + roster.

- **Barra de evento** (nueva, arriba del roster): `<select>` que ofrece **solo
  los eventos que aplican al grupo seleccionado**; al cambiar de grupo, si el
  evento actual no aplica, cae al primero válido. Al lado, fecha/hora del evento
  y una etiqueta con el tipo de grupo. Sin esto el líder no sabe para qué
  evento está capturando — era el hueco principal del diseño anterior.
- **Cabecera del grupo**: nombre 17px/700, línea de contexto con evento, fecha
  y "N de M marcados". Botones "Todos presentes" (secundario) y "Guardar N de
  M" (acento). Row con `flex-wrap:wrap`, título `min-width:0;flex:1 1 220px`,
  botones `white-space:nowrap`.
- **Barra de progreso** de 3px bajo la cabecera, relleno en acento,
  `transition:width .2s`.
- **Aviso de suplencia**: cuando el líder del grupo no reportó y captura un
  supervisor, banda `#fff2ef` con borde inferior `#ffe0d9`, texto
  `#7c1405`: "Estás marcando en nombre de X. El registro queda con tu nombre."
- **Roster**: Miembro (nombre + meta), tira de últimas 6, %, dos botones
  Presente/Ausente, Motivo. Presente activo = `#444141` con texto `#f8f4f4`;
  Ausente activo = acento sólido; justificada = `#fff2ef` con borde
  `#ffc4b8` y texto `#7c1405`; inactivos = superficie con borde `#d7d3d3`
  y texto `#7d7979`. Altura mínima 32px, radio 7px.
- **El `<select>` de motivo aparece solo tras marcar ausente**; elegir motivo
  pasa el estado de `absent` a `justified`, y limpiarlo lo devuelve a
  `absent`. Sin motivo se guarda igual.
- **Pie**: contador de visitas (− / valor / +, 34px por control) y la nota de
  qué implica guardar incompleto. El contador solo aparece si el evento
  permite visitas (`Event.allow_visitors?`); el valor persiste en
  `MeetingAttendanceGroup.visitor_count`, no en `Meeting`.
- **Toast** al guardar: banda inferior `#2d2b2b` con texto claro, nombrando
  evento, grupo, marcados y visitas.

### 5. Detalle de grupo

Matriz miembro × semana (celdas de 18px, radio 3px; presente `#605d5d`,
justificada `#ffe0d9`, ausente `#ec3013`, sin marcar `#eae7e7`) con leyenda.
Al lado, tarjeta **"Eventos que reporta"**: una fila por evento del tipo de
grupo con su promedio y barra propia, y etiqueta "define presencia" en el
evento de referencia. Es el único lugar donde los eventos de un grupo se ven
juntos, porque no se compara contra nadie. Luego 4 tarjetas de estadística.

### 6. Personas y 7. Perfil

Personas: tabla con Persona, Grupo, Mentor, tira de 6, %, Última vez, "Ver
perfil"; búsqueda por nombre y segmentado Todas / En riesgo / Líderes. Es la
entrada al perfil — no se llega al perfil sin listado.

Perfil: porcentaje grande (42px/700) con barras por semana (84px de alto),
notas del líder en tarjetas `#f8f4f4`, y columna de datos (teléfono,
cumpleaños, ingreso, grupos, familia) en filas divididas 1px. Enlace de
regreso "← Todas las personas".

## Interacciones y comportamiento

- Navegación: barra lateral; el conmutador de rol cambia alcance de datos, no
  layout. Toda fila de persona abre su perfil.
- Marcar asistencia: dos toques máximo. Un toque marca; el motivo es opcional y
  solo aparece si hay ausencia.
- "Todos presentes" marca todo el roster y muestra toast; no guarda.
- Guardar con roster incompleto es válido: los no marcados quedan `unmarked` y
  siguen apareciendo como pendientes en el cumplimiento.
- Estados de foco: `:focus-visible { outline: 2px solid #ec3013; outline-offset: 2px }`.
- Hover: superficies a `#f8f4f4`, bordes a `#bab6b6`, acento a `#dd2b0f`.
- Responsivo: todas las tablas anchas van en `overflow-x:auto` con
  `min-width`; los rows `space-between` de cabeceras envuelven.

## Estado

| Estado | Para qué | Dónde vive en producción |
| --- | --- | --- |
| `screen` | Pantalla activa | Ruta LiveView |
| `role` | Líder de red / de grupo | Actor y políticas Ash |
| `scopeEventId` | Evento del panel | Query param |
| `rango` | Periodo de análisis | Query param |
| `weekIdx` | Semana del cumplimiento | Query param |
| `eventId` | Evento de la captura | Estado de la LiveView (el `<select>` de cabecera); el `Meeting` se resuelve de (grupo, evento, semana). **No** es segmento de ruta |
| `groupId` | Grupo en captura | Ruta (`/groups/:id/attendance`) |
| `statuses`, `reasons` | Marcas del roster | `Attendance.set_status` |
| `visitors` | Visitas del meeting | `visitor_count` en `MeetingAttendanceGroup`, gated por `Event.allow_visitors?` |
| `umbral`, `justCuts` | Configuración de alertas | Config por organización (ver PLAN) |
| `contacted` | Contacto registrado | Persistencia nueva (ver PLAN) |
| `query`, `filtro` | Filtros de Personas | Query params |

## Tokens

Del sistema Modernist, con dos desviaciones deliberadas pedidas por el cliente
(el estilo original se leía como interfaz antigua): **radio 7–8px en lugar de
0** y **bordes de 1px en lugar de reglas de 2px**. Todo lo demás sale de
`mockups/_ds/modernist-.../styles.css`, que va incluido.

**Color**

| Rol | Valor |
| --- | --- |
| Fondo de página | `#eae7e7` |
| Superficie de tarjeta | `#eae9e9` |
| Superficie tenue / hover | `#f8f4f4` |
| Borde | `#d7d3d3` · borde fuerte `#bab6b6` |
| Divisor de fila | `#eae7e7` |
| Texto | `#201e1d` · secundario `#7d7979` · tinta de datos `#605d5d` |
| Acento | `#ec3013` · hover `#dd2b0f` · texto sobre tinte `#7c1405` |
| Tintes de acento | `#fff2ef` / `#ffe0d9` / `#ffc4b8` |
| Inversos | `#2d2b2b` fondo, `#f8f4f4` texto |

**Tipografía** — Archivo en todo. 26/700 título de página, 20/700 título de
pantalla, 17/700 nombre de grupo, 14/600 título de tarjeta, 13 cuerpo y tablas,
12 secundario, 11 etiquetas. Cifras siempre con
`font-variant-numeric:tabular-nums`.

**Espaciado** — padding de tarjeta 14px/16px, de barra 12px/22px, celdas de
tabla 9–10px, gaps 12/16px, radios 7px (controles) y 8px (tarjetas), sombra
`0 1px 2px rgba(32,30,29,.14)`.

## Mapeo contra el dominio real

| Concepto del mockup | En el repo |
| --- | --- |
| Marca Presente/Ausente | `Attendance.set_status` (`:unmarked/:present/:absent/:justified`) |
| Motivo de ausencia | `Attendance.absence_reason` (`:illness/:travel/:work_or_study/:family/:other`) + `absence_reason_note` |
| Evento de la captura | `Event` con `tracks_attendance?`, y su `Meeting` de la semana |
| "Eventos que aplican al grupo" | `Event.reporting_group_type_id` = tipo del grupo (más `reporting_title_id` para oficios) |
| Roster del grupo | `MeetingAttendanceGroup` → memberships activas |
| Tira de 6 semanas y % | `MemberAttendanceReport.by_member/3` |
| Roll-up por grupo | `AttendanceReport.by_group/3` / `EventAttendanceReport` |
| Tipo de grupo | `GroupType` (por organización) |

Nada de esto necesita campos nuevos. Lo que **sí** falta está en `PLAN.md`:
atribución de quién marcó, evento que define presencia, configuración de
alertas y registro de contacto.

## Assets

Ninguno propio. Iconografía prevista: Lucide. Fuente: Archivo (Google Fonts).
El mockup no usa imágenes.
