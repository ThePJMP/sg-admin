# Guion de prueba de usabilidad — SG Admin

Para quien conduce las sesiones (no para el líder que prueba). Cada sesión dura unos 45 minutos y se hace con un líder a la vez.

**Qué queremos saber:** si un líder poco experimentado puede hacer su seguimiento sin ayuda y sin sentir que le dieron más trabajo. Evaluamos la herramienta, no a la persona.

## 1. Antes de empezar

**Quién hace qué.** Nueve tareas no caben en una sola persona. Reparte así:

| Tipo de participante | Cuenta | Tareas | Duración aprox. |
|---|---|---|---|
| Líder de célula | Juan Pérez | T1–T7 | 40–45 min |
| Líder de red o coordinador | Laura Mendoza | T1 (variante), T3, T9, T10, T11 | 35–40 min |
| Equipo de seguimiento | Rosa Medina | T8 | 15 min |

Una misma persona puede hacer T8 con Rosa y T9 con Laura si es líder de red, pero cambiar de cuenta a media sesión estorba: ábrelas antes en perfiles de navegador distintos.

**Prueba piloto.** Antes de las sesiones reales, haz **una completa con un compañero** (no con un líder). Sirve para medir el tiempo, comprobar que los seeds y las cuentas funcionan y corregir el guion. No cuenta como resultado.

**Participantes (3 a 5)**
- Al menos 2 líderes de célula con poca experiencia con sistemas.
- 1 líder de red o coordinador.
- Si se puede, 1 persona de más de 55 años (prueba la letra pequeña).
- No uses a quien ya vio el sistema ni a quien lo construyó.

**Preparación**
- Usa un entorno de prueba con datos ficticios, **nunca** el de producción con gente real.
- Para dejar la base lista (y para repetirla antes de **cada** sesión, porque cada prueba modifica datos): detén el servidor y corre `mix usability.reset`. Recrea la base con `priv/repo/seeds.exs` y `priv/repo/seeds_usabilidad.exs`. Luego arranca el servidor.
- Entra con cada cuenta por magic link (en dev, la pantalla de acceso tiene el botón **Dev · Abrir buzón de correos**, que abre `/dev/mailbox`) **antes** de la sesión, para no gastar tiempo en el acceso:

| Rol | Correo | Tareas |
|---|---|---|
| Líder de célula (Los Olivos con 10 personas y Nuevo Amanecer con 5) | `juan.perez@example.com` | T1–T7 |
| Líder de red y coordinadora del proceso | `laura.mendoza@example.com` | T1 (variante), T3, T9, T10, T11, aprobar cierres |
| Equipo de seguimiento (rol Registro) | `rosa.medina@example.com` | T8 |
| Admin | `admin@example.com` | Solo para preparar |

- Para la supervisión (T10, T11) la base trae: a Rosa Medina y Diego Castro con una alerta (Valentina Rojas) cuyo último contacto fue **antes** de sus últimas faltas y sin acciones en 14 días, para que Laura los vea «Sin movimiento» en «Tu equipo»; y dos sugerencias de miembros pendientes (Beatriz Montalvo, hace 6 días, y Óscar Peralta, ayer). Un test automático (`test/sg_admin/demo_seeds_test.exs`) falla si esos datos dejan de existir.
- Lo que ya trae la base: la reunión de esta semana generada y sin marcar; Carlos Ramírez con 3 faltas seguidas sin contactar (la alerta de T3/T4); Ana Torres con faltas justificadas; una tarea vencida y otra próxima de Juan (T5); seguimientos en el tablero.
- El líder usa **su propio teléfono**, o uno prestado con la pantalla a tamaño normal. Es lo que usará de verdad.
- **El teléfono tiene que poder abrir la app.** `localhost:4000` solo existe en tu computadora. Usa un túnel (por ejemplo Cloudflare o los dev tunnels de VS Code) apuntando a `localhost:4000`. Para que los enlaces de los correos también apunten al túnel (`config/dev.exs`):
  1. Pon solo el host en `PHX_HOST`, **sin** `https://` (el esquema y el puerto ya van por defecto como `https` y `443`).
  2. Arranca el servidor con la variable puesta en esa misma línea, o exportada: `PHX_HOST=<tu-túnel> TIDEWAVE_TOOLBAR=false iex -S mix phx.server`. (`TIDEWAVE_TOOLBAR=false` oculta el botón flotante de Tidewave, que le estorba al participante; el resto de Tidewave sigue funcionando.) Un `echo $PHX_HOST` no basta: si no está exportada (`printenv PHX_HOST`), `mix` no la ve. Nada carga el `.env` solo.
  3. Comprueba en `iex` que `SgAdminWeb.Endpoint.url()` devuelva `"https://<tu-túnel>"`. Si devuelve `localhost`, el servidor arrancó sin la variable: reinícialo.
  4. Pide un enlace **nuevo**: los correos viejos del buzón conservan `localhost`.
  5. Los túneles rápidos de Cloudflare cambian de dirección cada vez que se reinician; si reinicias el túnel, repite desde el paso 2.
  6. Comprueba la conexión desde el teléfono **antes** de la sesión.
- **Cuidado con el túnel:** expone también `/dev/mailbox` y `/dev/dashboard`, y quien tenga la URL podría entrar como cualquiera. Úsalo solo con datos ficticios, no compartas el enlace y ciérralo al terminar.
- Alguien graba la pantalla o toma notas. **Pide permiso** antes de grabar, explica que es solo para mejorar el sistema y no pongas el nombre del participante en las notas, solo un código (P1, P2…).
- Si es solo tú, usa la hoja del punto 6.

## 2. Cómo conducir

- Lee las tareas tal cual, sin decir el nombre de los botones ni de las pantallas.
- **No ayudes.** Si se atora, espera. Si pasan unos 2 minutos sin avanzar, pregunta "¿qué esperarías que pasara?" y, si sigue sin salir, anótala como **no completada** y pasa a la siguiente.
- Pide que piense en voz alta: "dime qué estás pensando y qué buscas".
- No justifiques ni defiendas el sistema. Si dice "no entiendo esto", anótalo y pregunta "¿qué creías que significaba?".
- Cuenta toques y errores, no solo si lo logró.

**Frase de apertura (léela):**
> "Gracias por ayudarnos. Estamos probando el sistema, no a ti. Si algo te confunde, es culpa del sistema, y eso es justo lo que queremos saber. Piensa en voz alta. No puedo ayudarte mientras haces las tareas, pero quiero ver cómo lo harías tú sola o solo. Puedes parar cuando quieras."

## 3. Tareas

Cada tarea tiene un escenario (lo que lees), el camino esperado, cómo se mide el éxito y lo que vigilamos.

### T1 — Tomar la asistencia (flujo F1)
> "Hoy es miércoles y acaba de terminar la reunión de **Grupo Los Olivos**. Registra quién vino. Dos personas no vinieron: **Ana Torres** te avisó que estaba enferma, y de **Carlos Ramírez** no sabes por qué faltó."

- **Éxito:** deja a todos marcados, con Ana y Carlos como ausentes, y a Ana con el motivo "Enfermedad". Carlos queda sin motivo (dejarlo así es válido).
- **Observa:** si encuentra «Pasar lista» en la barra inferior; si usa "Todos presentes" y corrige las dos excepciones; si entiende la hoja de motivo al marcar ausente y la cierra sin atorarse cuando no conoce el motivo; si se da cuenta de que el motivo de Ana cambia lo que la alerta de ella dice después; cuántos toques le cuesta.
- **Usa teléfono:** la hoja de motivos es del móvil (en escritorio el selector aparece en la fila). Haz esta tarea en el teléfono.
- **Nota:** Juan lidera dos grupos, así que antes de la captura verá la lista "¿De qué grupo?". Observa si la entiende y elige el correcto.
- **Variante (con Laura Mendoza, 3 grupos):** hazla con **Grupo Las Palmeras** para no tocar los grupos de Juan.

### T2 — Una semana sin reunión (F1)
> "Esta semana **Grupo Nuevo Amanecer**, tu otro grupo, no se reunió por un feriado. Deja constancia."

*(Va en otro grupo que T1, así que no se pisan aunque las haga la misma persona.)*

- **Éxito:** marca "No hubo reunión" sin registrar ausencias falsas.
- **Observa:** si encuentra el botón; si duda entre eso y dejar todo vacío.

### T3 — ¿A quién debo llamar? (F2)
> "Quieres saber si hay alguien de tu grupo que necesite que lo llames hoy. Averígualo."

- **Éxito:** llega a la lista de Alertas y nombra a quién contactar.
- **Para el que conduce:** Alertas también muestra una línea de "sin registro" por los grupos que no han marcado esta semana. No es un error; observa si el participante la confunde con las alertas de personas.
- **Variante con Rosa Medina o Diego Castro:** Valentina Rojas fue contactada antes de volver a faltar; la línea dice «Contactado el …, pero volvió a faltar. Llamar de nuevo.» Observa si lo entiende sin explicación.
- **Observa:** **es la prueba clave de la hipótesis principal.** ¿Lo ve desde Hoy? ¿Usa el atajo "Personas a quienes escribir" (que despliega la lista en la misma pantalla), la barra inferior "Alertas" o el enlace "Ver todas →" del panel desplegado? ¿Se desorienta porque el atajo no cambia de pantalla? ¿Entiende el motivo de cada persona?

### T4 — Dejar constancia de una llamada (F2)
> "Acabas de llamar a una de esas personas y platicaron un rato. Deja constancia."

- **Éxito:** registra el contacto (llamada). La persona **no sale** de la lista: queda con la marca «Contactado el …» y el botón «Deshacer».
- **Observa:** si entiende "Registrar contacto"; si escribe nota; si le parece trabajo extra (pregúntalo después).

### T5 — Una tarea para la semana (F5 y F3)
> "Quieres acordarte de visitar a María el próximo sábado. Deja un recordatorio para eso. Luego, marca como hecha una tarea que ya tenías pendiente."

- **Éxito:** crea la tarea con fecha y completa una pendiente desde Hoy.
- **Observa:** si encuentra a María López (Gente o la búsqueda); si encuentra el tipo "Tarea"; si ubica el atajo "Mis tareas" (despliega "Pendientes" en la misma pantalla) y "Completar".

### T6 — Encontrar a alguien (Gente)
> "Necesitas ver cuántas veces ha faltado Carlos últimamente."

- **Éxito:** llega al perfil de Carlos y lee su asistencia.
- **Observa:** si usa la búsqueda, los segmentos o el menú "Más"; cuánto tarda; si entiende el nombre "Necesitan atención".

### T7 — Agregar a una persona nueva (F4)
> "Llegó una persona nueva a tu grupo, Ana Ruiz. Agrégala a **Grupo Los Olivos**."

- **Éxito:** la deja en el grupo sin duplicarla.
- **Observa:** si busca primero antes de crear; si entiende "miembro" frente a "invitado"; si elige el grupo correcto (Los Olivos, no Nuevo Amanecer).

### T8 — Seguimiento de una persona nueva (F9 y F12) — con Rosa Medina (rol Registro)
> "Anoche en la celebración, Marcos Díaz hizo una decisión. Quieres que alguien lo siga. Haz lo necesario."

- **Éxito:** registra la decisión. Rosa no asigna responsable: la persona queda en "Sin asignar" para la coordinación. Opcional: con Laura Mendoza, pídele después que la persona quede a cargo de alguien.
- **Observa:** **prueba del vocabulario nuevo.** ¿Entiende "Seguimiento de nuevos", "proceso", "paso", "responsable"? ¿Dice una palabra distinta a las nuestras? Anótala textual.

### T9 — Revisar la red (F7) — con Laura Mendoza
> "Quieres saber si todos los grupos que lideras registraron la semana pasada."

- **Éxito:** localiza el cumplimiento por grupo.
- **Observa:** si encuentra el atajo "Cómo va el grupo" (ya no hay métricas colapsadas en Hoy); si encuentra la semana correcta y el camino de vuelta ("← Volver al inicio").

### T10 — ¿Cómo va mi equipo? (supervisión) — con Laura Mendoza
> "Eres responsable de varios líderes. Quieres saber cuál de ellos podría necesitar tu apoyo esta semana."

- **Éxito:** nombra a Rosa Medina y/o Diego Castro y dice por qué (tienen a alguien por contactar y no han registrado acciones en dos semanas), sin que se lo señalen.
- **Observa:** si lo ve desde Hoy en la tarjeta «Tu equipo» o va a Gente › Líderes; si entiende «Sin movimiento» frente a «Sin pendientes» (¿lo lee como reproche, como alerta o como información?); si distingue a un líder inactivo de uno sin nada que hacer; qué haría después (¿llamarlo?). **Anota textual** la palabra que use para describir a un líder en «Sin movimiento».
- **Para quien conduce:** la tarjeta carga unos instantes después de abrir Hoy (muestra un esqueleto). Si el participante dice «no veo nada», espera esa carga antes de intervenir.

### T11 — Personas esperando tu respuesta (F11) — con Laura Mendoza
> "Algunos líderes sugirieron sumar gente a sus grupos y esperan que alguien lo apruebe. Atiéndelo."

- **Éxito:** aprueba a una persona y rechaza a otra (o dice por qué no rechazaría) desde Hoy, sin entrar a cada grupo.
- **Observa:** si encuentra «Por aprobar» solo; si entiende cuánto lleva esperando cada una; si busca un motivo de rechazo que no existe (hoy el rechazo no pide motivo ni avisa a quien sugirió: anótalo si lo echa de menos).
- **Reinicia los datos** (`mix usability.reset`) antes de repetirla: cada respuesta quita la fila.

## 4. Preguntas finales (5 minutos)

1. ¿Qué fue lo más fácil? ¿Y lo más confuso?
2. ¿Hubo algún botón o palabra que no entendiste?
3. ¿Usarías esto cada semana? ¿En qué momento y desde dónde (teléfono, computadora)?
4. ¿Sientes que te da más trabajo o que te ayuda a cuidar a la gente? ¿Por qué?
5. ¿Qué falta que necesitarías?
6. En una escala de 1 a 5, ¿qué tan fácil fue usarlo?
7. Si se lo explicaras a otro líder, ¿qué le dirías que busque primero?

## 5. Cómo interpretar

| Señal | Qué significa |
|---|---|
| 2 o más participantes fallan la misma tarea | Problema real de diseño; corregir antes de seguir |
| Alguien duda más de 15 segundos en una pantalla | Etiqueta o diseño poco claro |
| Usa palabras propias distintas a las del sistema | Candidato a renombrar |
| Dice "es mucho trabajo" en T4 o T5 | Riesgo para el objetivo principal; simplificar |
| Se equivoca y no se da cuenta | Falta retroalimentación |

**Gravedad:** 1 = estorba un poco · 2 = lo hace lento · 3 = no puede completar la tarea · 4 = lo hace dejar de usar el sistema.

## 6. Hoja de registro (una por participante)

**Participante:** __________ **Rol:** __________ **Fecha:** ________ **Dispositivo:** __________

| Tarea | ¿Completó? (sí / con duda / no) | Tiempo | Errores | Lo que dijo textualmente | Gravedad |
|---|---|---|---|---|---|
| T1 | | | | | |
| T2 | | | | | |
| T3 | | | | | |
| T4 | | | | | |
| T5 | | | | | |
| T6 | | | | | |
| T7 | | | | | |
| T8 | | | | | |
| T9 | | | | | |
| T10 | | | | | |
| T11 | | | | | |

**Escala de facilidad (1–5):** ____ **Observaciones generales:** ______________________

## 7. Al terminar todas las sesiones

1. Junta las hojas y cuenta cuántos fallaron cada tarea.
2. Lista los problemas por gravedad y por cuántas personas los tuvieron.
3. Arregla primero lo de gravedad 3–4 que repitieron 2 o más personas.
4. Anota los cambios en `docs/UX_ANALISIS.md` y repite una ronda corta con 2–3 personas nuevas.

## 8. Qué hipótesis mías ponen a prueba estas tareas

| Hipótesis | Tarea |
|---|---|
| Alertas ahora es alcanzable y útil en móvil | T3, T4 |
| La lista de grupos de `/attendance` evita confusión | T1 (Juan, 2 grupos) y su variante con Laura (3 grupos) |
| Tres segmentos en Gente bastan | T6 |
| El vocabulario nuevo se entiende | T8 |
| Registrar un contacto no se siente como trabajo extra | T4, T5 |
| La letra pequeña es un problema | Sesión con persona mayor, observar al leer |
| El supervisor distingue a un líder inactivo de uno sin carga, sin sentirlo como vigilancia | T10 |
| Una sugerencia pendiente se responde sin entrar a cada grupo | T11 |
| «Volvió a faltar» tras un contacto se entiende y mueve a llamar de nuevo | T3 con Rosa o Diego (Valentina Rojas) |
