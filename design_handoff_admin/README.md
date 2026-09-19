# Handoff · Panel de administración del sistema

**Mockup:** `mockups/CRM Iglesia - Administración.dc.html` — sincronizado el 1 de
septiembre de 2026. Si algo de este README no aparece en ese archivo, el archivo
es viejo: pedir una copia fresca antes de asumir que el diseño falta.

**Sistema de diseño:** Modernist (`_ds/modernist-14f23433-.../styles.css`), con
las **mismas dos desviaciones deliberadas que ya usa Escritorio v2** (ver
`design_handoff_asistencia/README.md` §Tokens) — confirmadas en el código real
(`assets/css/app.css`, tema daisyUI de la app): **radio 7–8px en lugar de 0** y
**bordes de 1px `#d7d3d3` en lugar de reglas de 2px `#201e1d`**. Todo lo demás
(Archivo, acento `#ec3013` reservado para la acción primaria y el riesgo,
etiquetas de botón alineadas a la izquierda) viene de Modernist sin cambios.
Este mockup usaba el radio 0 / borde 2px original — ya corregido para que
Administración y Escritorio compartan el mismo lenguaje visual, el que la app
implementa de verdad. Las 7 pantallas de Fase 1 aún usan un lenguaje anterior a
esto; el plan acordado es migrarlas después, no adaptar este panel hacia atrás.

Referencia rápida de la desviación (aplica a todo el mockup):
tarjetas/tablas/diálogos con borde 1px + radio 8px + sombra `0 1px 2px
rgba(32,30,29,.06–.10)`; controles (botones, inputs, selects, segmentados) con
borde 1px + radio 7px; etiquetas y pastillas con radio 999px; el ítem de nav
activo es una píldora con fondo, borde y sombra — no una barra de acento a la
izquierda.

## 0. Quién usa esto

Un administrador técnico, uno o dos por iglesia. No es una pantalla de consulta
diaria: se entra a arreglar algo. Por eso la portada no es un dashboard de
métricas sino una lista de lo que está roto, y por eso las tablas priorizan
densidad y búsqueda sobre tarjetas y gráficas.

## 1. Estructura general

Barra lateral fija de 248px, fondo `#eae9e9`, borde derecho de 2px. Cuatro
grupos de navegación con encabezados de 10px en versalitas:

| Grupo | Secciones |
| --- | --- |
| Estructura | Eventos · Tipos de grupo · Grupos y líderes |
| Personas | Personas · Usuarios y roles |
| Reglas | Configuración de alertas · Motivos de ausencia |
| Sistema | Salud del sistema · Registro de auditoría |

El ítem activo lleva una barra de acento de 3px pegada al borde izquierdo y su
etiqueta pasa a peso 700. Los ítems con pendientes muestran una pastilla roja
con el conteo (Personas: duplicados sin resolver; Salud: incidencias abiertas).
Al pie, la identidad del administrador conectado.

El área principal abre con una cabecera de 28px/40px separada por una regla de
2px: título de 32px peso 800, bajada de 14px explicando qué decide esa pantalla,
y a la derecha la acción primaria en rojo. En las páginas de detalle, encima del
título aparece un enlace de retorno en versalitas.

**Sección de arranque: Salud del sistema.**

## 2. Salud del sistema

Cuatro métricas en una rejilla de 4 columnas fijas dentro de un marco de 2px,
separadas por líneas de 1px conseguidas con `gap` sobre fondo `#d7d3d3` (nunca
con `border-right`, que dibuja una línea de más en la última celda). Personas,
Grupos, Eventos, Registro esta semana. Número de 34px peso 800, etiqueta en
versalitas encima, nota gris debajo.

Debajo, la lista **Cosas que arreglar**: cada fila con un cuadro de 8px a la
izquierda —rojo si bloquea una medición, gris si es higiene—, título, detalle en
una línea y un botón de contorno que lleva a la sección donde se arregla. Las
seis incidencias del mockup son las que realmente rompen algo:

1. Grupo sin líder (nadie puede registrar).
2. Tipo de grupo sin eventos asignados (sus grupos no salen en ningún panel).
3. Dos fichas que parecen la misma persona.
4. Usuario invitado que nunca ha entrado y su grupo lleva 3 semanas sin registro.
5. Usuarios sin ficha de persona vinculada.
6. Persona sin grupo.

No se ordenan por fecha sino por lo que invalida un número.

## 3. Tablas (Eventos, Tipos, Grupos, Personas, Usuarios, Motivos)

Las seis comparten un mismo armazón:

- **Barra de herramientas:** campo de búsqueda con borde de 2px (máx. 340px),
  segmentado Activos / Todos, y a la derecha el conteo `N de M registros`.
  El filtro Activos oculta lo archivado; es el estado por defecto.
- **Tabla:** marco de 2px, encabezado sobre `#eae9e9` con regla inferior de 2px,
  celdas de 11px en versalitas color `#605d5d`; filas de 14px separadas por 1px
  `#d7d3d3` con hover `#f8f4f4`. Primera columna en peso 600, el resto en
  `#605d5d`.
- **Tres tratamientos de celda**, y solo tres: texto plano, pastilla de contorno
  gris (valores de catálogo: rol, sí/no, efecto), y pastilla de alerta con
  fondo `#ffe0d9` y borde de acento para lo que está mal (Sin líder, Sin eventos
  asignados, Duplicado, Nunca, Sin ficha de persona).
- **Acciones por fila:** `Abrir` y `Archivar`, subrayadas, alineadas a la derecha.
- **Nota al pie** de la tabla cuando hay una regla que la tabla no explica sola.

Columnas por sección:

| Sección | Columnas |
| --- | --- |
| Eventos | Evento · Cadencia · Define presencia · Tipos que lo reportan · Grupos · Estado |
| Tipos de grupo | Tipo · Eventos que reporta · Grupos · Estado |
| Grupos y líderes | Grupo · Dentro de · Líder · Tipo · Red · Personas · Estado |
| Personas | Nombre · Grupo · Red · Última asistencia · Acceso · Estado |
| Usuarios y roles | Usuario · Correo · Rol · Alcance · Persona vinculada · Último acceso |
| Motivos de ausencia | Motivo · Efecto sobre la racha · Usos este mes · Estado |

Los formularios de alta de Tipos, Grupos, Personas, Usuarios y Motivos **están
pendientes de diseño**: hoy el botón primario de esas secciones no abre nada.
Decisión pendiente: si todos van a página propia como Eventos, o si algunos
caben en un panel lateral.

## 4. Persona ↔ Usuario

**Una persona y un usuario son dos cosas distintas y la relación es opcional en
ambos sentidos.** La ficha de persona es el sujeto de la asistencia; el usuario
es una credencial de acceso que se cuelga de esa ficha.

- **Persona sin usuario** — el caso normal. La gran mayoría de los 412 registros
  nunca entra al sistema. La columna Acceso dice `Sin acceso` en texto plano, sin
  connotación de error.
- **Persona con usuario** — la columna Acceso muestra el rol como pastilla
  (`Líder de grupo`, `Líder de red`, `Administrador`). Un líder registra
  asistencia y a la vez es alguien a quien se le registra: aparece en la lista de
  su propio grupo.
- **Usuario sin persona** — permitido pero señalado. La columna Persona vinculada
  muestra `Sin ficha de persona` como pastilla de alerta, y la nota al pie
  explica la consecuencia: puede administrar, pero no aparece en ninguna lista de
  asistencia ni recibe alertas sobre sí mismo. Es correcto para un administrador
  técnico que no congrega; es un error para un líder de grupo.

Implicaciones para la implementación:

- El vínculo es `1:1` y nullable en las dos direcciones (`Person.user_id`).
- Al invitar a un usuario, el formulario debe ofrecer buscar una ficha existente
  antes que crear una nueva. Crear usuario y persona por separado es la vía por
  la que se generan la mitad de los duplicados.
- **Al fusionar dos personas**, si ambas tienen usuario vinculado hay que
  resolver cuál credencial sobrevive antes de confirmar. El mockup muestra el
  caso simple (ninguna de las dos tiene acceso); el caso con dos credenciales
  necesita un paso extra que aún no está diseñado.
- Archivar una persona con usuario vinculado debe revocar o suspender el acceso,
  no dejar una credencial huérfana apuntando a una ficha archivada.

## 5. Detalle de evento

Única página de detalle diseñada. Rejilla de dos columnas que colapsa a una sola
cuando la izquierda bajaría de 340px.

Columna principal: Nombre y Cadencia lado a lado; debajo, en un marco de 2px, la
casilla **Este evento define presencia** con su explicación —la asistencia cuenta
para los porcentajes del Panel de red y para las rachas que disparan alertas;
desactivarlo sirve para lo que se registra pero no mide compromiso, como un
retiro anual. Más abajo, la lista de **tipos de grupo que lo reportan** con
casillas y el número de grupos de cada tipo.

Aside: **Alcance resultante** — número grande de grupos que reportarán el evento,
recalculado en vivo al marcar tipos, más una frase que cambia según el flag de
presencia. Al pie del aside, la zona destructiva.

Las casillas son cuadros de 20-22px con borde de 2px y un cuadro de acento de
10-12px dentro cuando están activas. Sin `<input type=checkbox>` nativo, sin
esquinas redondeadas, sin interruptores tipo switch.

## 5b. Detalle de grupo · Personas del grupo

Bloque inferior de la página de detalle de grupo. La tabla lista a quién le
pide asistencia este grupo: Nombre (con la fecha de alta debajo), Acceso,
Última asistencia, y las acciones a la derecha.

### Añadir personas (modal)

Una sola acción primaria roja, **Añadir personas**, abre un modal. No hay
desplegable ni campo de texto libre en la página: se descartaron porque dos
entradas con un solo botón dejan ambiguo a cuál obedece, un `<select>` no
escala más allá de unas decenas de personas y no desambigua homónimos, y poner
"crear persona nueva" al mismo peso que "buscar existente" convierte teclear un
nombre en el camino de menor resistencia, que es exactamente como se generan
los duplicados que luego hay que fusionar.

El modal, 620px máximo, marco de 2px, sin radio:

1. Título `Añadir personas a <nombre del grupo>` y una línea que advierte que
   añadir a alguien que ya está en otro grupo **lo mueve** a este.
2. Fichas negras con las personas ya seleccionadas, encima del buscador. Cada
   una se quita con clic (× a la derecha). Es lo que permite ver "van 12" antes
   de confirmar.
3. Campo de búsqueda, ancho completo. Filtra mientras se escribe sobre el
   catálogo completo de personas de la iglesia. **La comparación normaliza
   acentos y mayúsculas** (`NFD` + quitar diacríticos): escribir `maria`
   encuentra `María`. No se busca por otros campos en esta versión.
4. Resultados en lista con scroll (mínimo 120px de alto, borde de 2px arriba y
   abajo). Cada fila: casilla cuadrada de 19px con borde de 2px —relleno de
   acento con ✓ cuando está marcada—, nombre en peso 600 y debajo, en gris de
   12px, **el dato que desambigua: grupo actual · red**, o `Sin grupo · alta
   <fecha>` para quien no tiene. Sin ese dato no se puede distinguir a dos
   María González, y hay dos en el catálogo a propósito.
5. Quien ya pertenece al grupo aparece en la lista al 45% de opacidad, con la
   casilla inerte y la leyenda `Ya está en el grupo` en lugar de su grupo. No se
   oculta: ocultarlo produce el "no aparece, la busco otra vez".
6. Sin texto escrito, la lista muestra `Escribe para buscar entre las N
   personas de la iglesia`. Nunca se vuelca el catálogo completo de golpe.
7. **Crear persona nueva es subordinado y condicional.** Solo cuando la
   búsqueda no devuelve nada aparece `No hay nadie llamado «Ruth Palacios» en
   la iglesia` y un botón de contorno `Crear persona nueva con ese nombre`. Al
   pulsarlo, esa persona entra a las fichas de selección como una más y el
   buscador se vacía. La ficha se crea de verdad al confirmar, no antes.
8. Pie: la primaria nombra el resultado y su conteo —`Añadir 3 personas al
   grupo`, singular cuando es una— y está deshabilitada (gris `#d7d3d3`, sin
   cursor) mientras no haya nadie seleccionado. Junto a ella, `Cancelar`.

Al confirmar: el modal cierra, las filas nuevas entran en la tabla con
`Desde hoy` y una pastilla roja `Recién añadida`, el conteo de "Personas
activas" del panel lateral se recalcula, y sale el toast (`3 personas se
añadieron al grupo`). Cancelar descarta la selección completa sin preguntar.

### Sacar del grupo

Sin modal. Al pulsar `Sacar`, las acciones de esa fila se sustituyen en el
sitio por `¿Sacar del grupo?` + botón rojo `Sí, sacar` + botón de contorno
`No`. Solo una fila puede estar en ese estado a la vez. Confirmar quita la fila
y saca un toast que recuerda la regla: `<nombre> salió del grupo · su historial
anterior se conserva`. Es reversible volviéndola a añadir, y por eso no merece
el peso de un diálogo modal —a diferencia de archivar o borrar el grupo entero,
que sí lo llevan (§9).

## 6. Fusión de duplicados

Se llega desde Personas (fila marcada `Duplicado`) o desde Salud. Aviso arriba
explicando que el historial de ambas fichas se une bajo la que se conserve y la
otra queda archivada con su rastro intacto.

Las dos fichas se comparan lado a lado en celdas separadas por líneas de 2px,
con los mismos cinco datos en el mismo orden —Grupo, Teléfono, Alta, Registros,
Última asistencia, Acceso— para que la diferencia salte por posición. La elegida
lleva una pastilla roja `Conservar`. Abajo, la acción primaria nombra el
resultado (`Fusionar en Sofía Martínez`) y junto a ella la salida honesta: `No
son la misma persona`.

## 7. Configuración de alertas

Regla base de toda la iglesia. Un líder de red puede endurecerla, nunca aflojarla.

- **Umbral**: segmentado de 2 / 3 / 4 ausencias seguidas. El contenedor usa
  `width:fit-content;max-width:100%` con `flex-wrap` — con `width:max-content`
  se desborda de su columna.
- **Tres conmutadores**: una ausencia justificada corta la racha; avisar al líder
  de red cuando un grupo lleva dos semanas sin registrar; vigilar aparte a los
  recién llegados.
- **Aside**: cuántas personas quedarían en riesgo hoy con la regla activa. El
  número cambia al mover el umbral: es lo que convierte la configuración en una
  decisión informada en vez de un número al azar.

## 8. Registro de auditoría

Lectura directa del **paper trail de Ash** que ya existe en el proyecto. Tres
columnas: cuándo (150px, cifras tabulares), quién (170px, peso 600), y qué —
acción en peso 700 seguida del objeto en gris, con el cambio concreto debajo en
monoespaciada (`define_presence: false → true`). Sin filtros, sin paginación y
sin edición en esta versión. No se purga desde aquí.

## 9. Acciones destructivas

Acordado: archivar por defecto, borrar con confirmación escrita.

- **Archivar** es un clic. El diálogo explica la consecuencia real —sale de las
  listas activas, deja de contar en promedios, el historial permanece, se puede
  restaurar— y confirma con un botón rojo.
- **Borrar definitivamente** solo aparece en la zona destructiva de una página de
  detalle, con borde de acento y texto `#ae1800`. Exige escribir el nombre exacto
  del registro; hasta entonces el botón de confirmación se muestra inerte en gris
  `#d7d3d3`, no deshabilitado con opacidad. El cuerpo del diálogo dice qué se
  pierde en números concretos ("el evento y sus 1.284 registros de asistencia").
- La fusión pide escribir `FUSIONAR`.
- El diálogo es un panel de 2px sobre un velo `rgba(32,30,29,.55)`, máximo 520px.
- Tras confirmar aparece un toast oscuro centrado abajo durante 2,6 s.

## 10. Props del componente

| Prop | Tipo | Efecto |
| --- | --- | --- |
| `umbralDefault` | 2–4 | Umbral de ausencias con el que abre la configuración |
| `permitirBorrado` | booleano | Oculta el borrado definitivo en las páginas de detalle |
| `mostrarAuditoria` | booleano | Retira la sección de auditoría de la navegación |

## 12. Cargos

Nueva sección en **Estructura**, junto a Grupos y líderes. Cubre `Title` /
`ProfileTitle` del dominio: cargos transversales de la iglesia (Anciano,
Diácono, Tesorero) **independientes del rol dentro de un grupo** — alguien es
Miembro de su célula y Anciano de toda la iglesia a la vez, sin contradicción.

La tabla lista cada cargo con quién lo tiene hoy. Su detalle es una sola
pantalla: renombrar, un formulario "Otorgar cargo" (persona + alcance —
`Toda la organización` o un grupo específico), la lista de personas con ese
cargo y "Revocar" por fila (mismo patrón de confirmación en línea que "Sacar"
del grupo, §5b). Eliminar un cargo revoca todos sus otorgamientos; usa la
misma zona destructiva de las demás páginas de detalle.

Esto resuelve una vista que existía en el código (`admin_titles_live.ex`,
`admin_title_live.ex`) pero era huérfana: solo se llegaba desde el menú de
Catálogo (ver §13), sin estilo y sin lugar en el nav.

## 13. Catálogo — retirada del alcance

`admin_catalog_live.ex` (árbol Organización → Grupos con alta de eventos,
miembros y tipos, en HTML sin estilar) **no está en el nav de Administración**
y duplica por completo lo que ya cubren Eventos, Tipos de grupo y Grupos y
líderes. Decisión: retirarla. Su única capacidad que no vive ya en otro lado
es la navegación en árbol para subgrupos anidados — la iglesia sí tiene varios
niveles reales (red › zona › célula, mentorías anidadas), así que esa
capacidad se conserva, pero dentro de la tabla ya rediseñada:

- **Grupos y líderes** ya muestra la jerarquía con sangría por nivel (columna
  Grupo) y la columna "Dentro de" nombra al padre directo — ver §3, la tabla
  ya implementada en el mockup.
- Cuando se diseñe el formulario de alta de grupo (pendiente, §3), debe llevar
  un campo **Grupo padre** opcional: mismo formulario para un grupo raíz y
  para un subgrupo, sin una pantalla de árbol separada.

## 14. Jerarquía de roles y permisos — decisiones

- Los roles de grupo son **jerárquicos**: Coordinador > Líder > Sublíder >
  Miembro. No son etiquetas planas — cada nivel implica los permisos del
  que sigue.
- **Solo Líder y superiores registran asistencia.** Un Sublíder o Miembro no
  ve la acción de tomar asistencia para el grupo.

## 15. Fuera de alcance

Métricas de asistencia (viven en el Panel de red), redes como sección propia
(hoy la red es un campo del grupo), importación masiva, branding y facturación.
