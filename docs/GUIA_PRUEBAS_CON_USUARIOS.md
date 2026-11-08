# Guía de pruebas con usuarios — SG Admin

Qué tipos de prueba podemos hacer con líderes y equipo, con qué datos del demo y qué decide cada una. El paso a paso de las sesiones moderadas está en [`GUION_PRUEBA_USABILIDAD.md`](GUION_PRUEBA_USABILIDAD.md); los flujos de referencia, en [`casos_de_uso/`](casos_de_uso/README.md).

## 1. Qué tipo de prueba elegir

| Tipo | Para qué sirve | Quién | Duración | Cuándo |
|---|---|---|---|---|
| **A. Sesión moderada** | Ver dónde se atora alguien sin ayuda. Mide éxito, tiempo y errores. | 1 líder a la vez + 1 persona que conduce | 45 min | Primero. Es la que da más información por persona. |
| **B. Ejercicio autónomo** | Que muchos líderes usen el demo por su cuenta, con tareas escritas, sin supervisión. | Todos los líderes, en su teléfono | 15–20 min | Después de A, cuando ya corregimos lo grave. |
| **C. Taller en vivo** | Aprender el sistema y probarlo a la vez: todos hacen lo mismo mientras alguien guía. | Grupo de 5–15 líderes | 60–90 min | Sirve de capacitación para el piloto. |
| **D. Prueba de roles** | Comprobar que cada rol ve y puede solo lo suyo (líder, red, registro, admin). | 1 persona por rol | 20 min por rol | Antes de dar cuentas reales. |
| **E. Prueba de configuración (admin)** | Que quien administra pueda armar y cambiar reglas sin ayuda. | Admin / pastor / coordinación | 30 min | Antes del piloto. |
| **F. Seguimiento en el tiempo** | Saber si lo usan solos varias semanas. No se mide en una sesión. | Los líderes del piloto | 3–4 semanas | Ya con datos reales. |

**Regla:** A y D antes que B y C. Si algo falla en una sesión moderada, no lo descubras con 15 líderes a la vez.

## 2. Preparar el demo (todas las pruebas)

Con el demo cargado en prod (`bin/sg_admin rpc 'IO.inspect(SgAdmin.Release.reset_demo())'`):

- **`reset_demo` se niega si hay usuarios reales** (cualquier correo que no sea `@example.com`) y devuelve un error sin borrar nada. Es a propósito: una vez que los líderes reales tengan cuenta, el demo ya no se puede recargar sobre esa base.
- **Cada prueba modifica datos.** Si dos líderes comparten cuenta, se pisan. Para B y C, lo mejor es repetir `reset_demo` antes de cada ronda; si no, que cada grupo de participantes use una cuenta distinta.
- **Los correos `@example.com` no llegan a nadie.** Antes de cada sesión genera un link por cuenta con `bin/sg_admin rpc 'IO.puts(SgAdmin.Release.demo_link("correo"))'` (sin el `IO.puts`, `rpc` no imprime nada). El link dura poco (el valor por defecto de AshAuthentication, unos 10 minutos): genéralo justo antes y pásalo por mensaje.
- **Las fechas son relativas al día de la carga.** Si el demo tiene más de 2–3 semanas, haz `reset_demo` otra vez: las faltas y tareas se verán viejas.
- **Dile a los participantes que es un demo**: los nombres son ficticios y nada de lo que hagan afecta a gente real.

### Probar el correo real en prod (antes de invitar a líderes)

El demo entra por links generados a mano; el correo real nunca se ha probado. En este orden:

1. **Carga el demo primero** (`reset_demo`). Después de crear cualquier usuario con correo real, `reset_demo` se negará a volver a correr.
2. **Comprueba el envío sin crear usuarios:** `bin/sg_admin rpc 'IO.inspect(SgAdmin.Release.test_email("tu@correo.com"))'`. Devuelve `{:ok, %{id: ...}}` si Resend lo aceptó, o `{:error, motivo}` (llave inválida, dominio sin verificar, remitente que no coincide con el dominio). Revisa también la carpeta de spam y que el remitente sea tu dominio.
3. **Prueba el correo del producto:** entra como `admin@example.com` (con `demo_link`), ve a `/admin/users` e invita **tu** correo real. Debe llegar el enlace de acceso, abrir `https://<PHX_HOST>/magic_link/…` y entrar con tu cuenta. Con eso quedas como usuario real, así que a partir de aquí no recargues el demo.
4. Variables que deben estar en prod: `RESEND_API_KEY`, `MAIL_FROM_ADDRESS` (en el dominio verificado), `PHX_HOST` (solo el host, sin `https://`).

### Cuentas del demo

| Correo | Rol | Qué tiene |
|---|---|---|
| `juan.perez@example.com` | Líder de célula | Grupos Los Olivos (10 personas), Las Higueras y Nuevo Amanecer (5). Carlos con 3 faltas sin contactar; tareas pendientes (una vencida). |
| `pedro.sanchez@example.com` | Líder de célula | Seguimientos de Miguel (ya contactado) e Isabel (en clases). |
| `laura.mendoza@example.com` | Líder de red y coordinación del proceso | Vista de red, aprobar cierres, bandeja «Sin asignar». Supervisión: «Tu equipo» (Rosa y Diego «Sin movimiento») y «Por aprobar» (2 sugerencias). |
| `rosa.medina@example.com` | Equipo de seguimiento, rol Registro; también líder de célula (con Diego Castro) | Registra decisiones nuevas; no asigna responsable. Su grupo tiene la alerta de Valentina Rojas («volvió a faltar»). |
| `sofia.guzman@example.com` | Líder en la otra red | Para comprobar que no ve la red de Juan y Laura (prueba D). |
| `admin@example.com` | Administración | Estructura, usuarios, reglas, duplicados. |

### Cuentas del taller (un grupo por líder)

Para el taller (C) o el ejercicio autónomo con varias personas a la vez, `seeds_taller.exs` crea 10 líderes con su propio grupo en «Zona Taller» (Red Norte). Nadie pisa los datos de otro, y cada grupo trae el mismo reparto de escenarios con **nombres distintos**:

| # | Cuenta | Grupo | T1: 3 faltas (llamar) | T1: enferma | T4–T5: tareas sobre | T6: persona nueva | T7: invitado → miembro |
|---|---|---|---|---|---|---|---|
| 1 | `andrea.solis@example.com` | Grupo Taller 1 | Gloria Fuentes | Horacio Nieto | Irene Uribe | Andrea Nuevo | Leonel Acosta |
| 2 | `bernardo.cruz@example.com` | Grupo Taller 2 | Marta Hidalgo | Nelson Paredes | Olga Barrios | Bernardo Nuevo | Saúl Campos |
| 3 | `camila.ortega@example.com` | Grupo Taller 3 | Tania Jiménez | Ulises Rangel | Vera Duarte | Camila Nuevo | Yolanda Escobar |
| 4 | `damian.herrera@example.com` | Grupo Taller 4 | Alma Mejía | Bruno Trejo | Cecilia Fuentes | Damián Nuevo | Fabián Galindo |
| 5 | `esther.molina@example.com` | Grupo Taller 5 | Gloria Osorio | Horacio Acosta | Irene Hidalgo | Esther Nuevo | Leonel Ibarra |
| 6 | `fernando.gil@example.com` | Grupo Taller 6 | Marta Quintero | Nelson Campos | Olga Jiménez | Fernando Nuevo | Saúl Lugo |
| 7 | `gabriela.rivas@example.com` | Grupo Taller 7 | Tania Soto | Ulises Escobar | Vera Mejía | Gabriela Nuevo | Yolanda Nieto |
| 8 | `hugo.salinas@example.com` | Grupo Taller 8 | Alma Uribe | Bruno Galindo | Cecilia Osorio | Hugo Nuevo | Fabián Paredes |
| 9 | `ingrid.lara@example.com` | Grupo Taller 9 | Gloria Barrios | Horacio Ibarra | Irene Quintero | Ingrid Nuevo | Leonel Rangel |
| 10 | `joel.navarro@example.com` | Grupo Taller 10 | Marta Duarte | Nelson Lugo | Olga Soto | Joel Nuevo | Saúl Trejo |

**Supervisora del taller:** `supervisor.taller@example.com` (Sara Supervisora) lidera «Zona Taller» y no tiene grupo propio. En Hoy ve «Tu equipo» (los 10 líderes, cada uno con una tarea vencida y una persona por contactar y ninguna acción: «Sin movimiento») y «Por aprobar» (Pilar Sugerida en el grupo 1, Quique Sugerido en el grupo 2). Úsala para probar T10 y T11 con una persona que no sea Laura.

**Qué hace cada líder:** todos hacen las mismas 7 tareas de la tarjeta A (taller), pero sobre las personas de **su fila** de la tabla. Ejemplo, Andrea (fila 1): pasa lista marcando enferma a Horacio Nieto y dejando a Gloria Fuentes sin motivo; llama a Gloria (T2–T3); deja recordatorio y cierra la tarea vencida sobre Irene Uribe (T4–T5); agrega a «Andrea Nuevo» (T6); y convierte a Leonel Acosta en miembro (T7). Las dos personas restantes de cada grupo no tienen incidencias. La persona nueva lleva el nombre de pila del líder + «Nuevo» para que dos líderes no creen a la misma persona.

Cada grupo tiene 5 personas más el líder: una con **3 faltas seguidas** sin contactar (sale en Alertas), una con **2 faltas justificadas** por enfermedad, **dos tareas** (una vencida) sobre una tercera persona, dos sin incidencias, y el invitado de la tabla. La reunión de esta semana está sin marcar. Al cargar el demo, el seed imprime la tabla completa (quién tiene las 3 faltas, quién está enferma y sobre quién son las tareas) para repartirla.

Las tarjetas de [`TARJETAS_EJERCICIO_AUTONOMO.md`](TARJETAS_EJERCICIO_AUTONOMO.md) nombran a las personas de Juan Pérez. En el taller usa la **tarjeta A (taller)**, que las describe sin nombre. Verificado: el motor de alertas devuelve 1 alerta y 1 caso en seguimiento por grupo, y las tareas vencidas existen. En el navegador se recorrió solo Hoy y la lista de asistencia como Andrea Solís (alerta de Gloria Fuentes, 2 pendientes con la vencida primero, historial correcto); **no** el resto de las tareas ni las otras nueve cuentas.

### Casos ya sembrados

| Persona | Situación | Sirve para |
|---|---|---|
| Carlos Ramírez | 3 faltas seguidas, sin contacto; ya tiene un caso en «Seguimiento de ausencias» (En proceso) | Alertas, registrar contacto, abrir/ver seguimiento |
| Miguel Ortiz | 3 faltas, contacto ya registrado; su seguimiento de nuevo creyente ya cumple todo y está en «Cierre pendiente de aprobar» | Alertas no vuelve a pedir contacto; aprobar o devolver el cierre (F10) con Laura o Admin |
| Ana Torres | 2 faltas justificadas por enfermedad; caso nuevo sin responsable | Carril «En seguimiento» de Alertas; asignar responsable |
| Isabel Reyes | En clases, 5 de 8 lecciones (a propósito, no está lista) | Cierre: el botón «Pedir cierre» está bloqueado y dice qué falta |
| Tomás Herrera | Invitado (no miembro) en Los Olivos; el grupo tiene enlace de alta pública | Invitados y «Convertir a miembro» (F4); enlace de alta (F13) |
| Carlos Ramirez (ficha duplicada) | Mismo teléfono que Carlos Ramírez | Fusión de duplicados (admin) |
| Héctor Mena | Tarea vencida de Juan | Pendientes en Hoy (atajo «Mis tareas») |
| Valentina Rojas | Contactada hace 16 días, luego 3 faltas seguidas (grupo de Rosa y Diego) | Alerta que dice «volvió a faltar»; hace que Laura vea a Rosa y Diego «Sin movimiento» |
| Beatriz Montalvo, Óscar Peralta | Sugerencias de miembro pendientes (Nuevo Amanecer hace 6 días, Los Olivos ayer) | «Por aprobar» de Laura; los líderes de esos grupos no pueden aprobarlas (F11) |

## 3. Cobertura: qué flujos cubre el demo y la guía

Contrastado con los 20 flujos de [`casos_de_uso/`](casos_de_uso/README.md). Esta guía **prueba** los flujos; para **aprender**, el taller (C) los recorre en la «ruta de aprendizaje» de más abajo.

| Flujo | Datos en el demo | En esta guía |
|---|---|---|
| F1 Tomar asistencia | Sí | Guion T1, T2 |
| F2 Atender alerta | Sí (Carlos, Miguel, Ana, y Valentina para «volvió a faltar») | Guion T3, T4 |
| F3 Tareas pendientes | Sí (11, una vencida) | Guion T5 |
| F4 Miembros e invitados | Sí (invitado Tomás Herrera) | Guion T7 + escenarios de invitados (abajo) |
| F5 Perfil y notas | Sí | Guion T5, T6 |
| F6 Responsable de seguimiento | Sí (Ana sin responsable) | Escenario añadido |
| F7 Panel de red | Sí, incluida la supervisión de líderes («Tu equipo») | Guion T9, T10 |
| F8 Grupos que no reportan | Sí, en un demo recién cargado: el aviso viene activo y los grupos de «Zona Sur» no tienen historial, así que Sofía los ve en «Sin registrar» (Hoy y Alertas). **Una base ya existente conserva su ajuste guardado** (en desarrollo estaba apagado): actívalo en `/admin/alerts` | Entrar como Sofía tras `reset_demo`; no hay guion que lo recorra; **no probado con personas** |
| F9 Tablero de nuevos | Sí (4 casos) | Escenarios de red |
| F10 Cierre | Sí (Miguel pendiente, Isabel bloqueada) | Escenarios de red |
| F11 Aprobar sugerencias | Sí: dos sugerencias pendientes sembradas (se saltan el modo de creación del tipo de grupo, así que T7 no se rompe) | Guion T11. Para probar el *envío* de una sugerencia hay que cambiar el tipo de grupo a «requiere aprobación» (sesión aparte con admin) |
| F12 Nueva decisión | Sí (Rosa) | Guion T8 |
| F13 Alta pública | Enlace creado en Los Olivos | Escenario añadido |
| F14 Acceso | Solo por magic link generado a mano | Parte de la preparación |
| F15 Onboarding | **No**: todas las cuentas demo ya tienen ficha | Solo invitando a un correo real nuevo (`/admin/users`) |
| F16 Estructura | Sí | Prueba E |
| F17 Duplicados | Sí (Carlos) | Prueba E |
| F18 Usuarios y permisos | Sí | Prueba E y D |
| F19 Reglas | Sí | Prueba E |
| F20 Auditoría | Se llena sola con lo que se pruebe | Prueba E (mirar `/admin/audit` al final) |

### Qué se verificó de la supervisión (2026-11-07)

Solo con pruebas automáticas, **no en el navegador ni con personas**: `test/sg_admin/demo_seeds_test.exs` carga los tres seeds y comprueba que Laura ve a Rosa y a Diego «Sin movimiento», que la alerta de Valentina dice que volvió a faltar, que Laura tiene dos sugerencias por responder (la más antigua primero) y que el grupo no puede responder las suyas, y que la supervisora del taller ve a sus diez líderes y dos sugerencias. Pendiente: recorrerlo como Laura en el navegador y en teléfono, y medir si «Sin movimiento» se lee como reproche.

### Qué se verificó recorriendo el demo (2026-11-01)

Recorrido manual en el navegador, como Juan, Laura y Admin. **Funcionó de punta a punta:** Hoy y Pendientes, Alertas y registrar contacto (T3, T4), pasar lista con motivo y «No hubo reunión» (T1, T2), crear y completar una tarea (T5), Gente y perfil (T6), añadir una persona nueva y convertir un invitado (T7, F4), alta pública (F13: la persona aparece sin responsable en Casos y su tarea de bienvenida llega a la coordinación), asignar responsable (F6), aprobar un cierre (F10), panel de red (T9) y la configuración de ausencias del admin.

**En vista de teléfono (390×844, solo Juan):** Hoy, Alertas con registrar contacto y la hoja de motivos de ausencia («¿Sabes por qué faltó…?», con «No sé por qué») se ven y funcionan bien. Problemas: la lista de miembros era una tabla con scroll horizontal; ahora cada persona es una tarjeta con su rol y «Sacar» a la vista (la acción «Convertir a miembro» de un invitado no se volvió a comprobar en móvil); «Casos» no está en la barra inferior a propósito: vive dentro de «Gente», con un selector Personas / Casos. Es un navegador de escritorio con ventana angosta, **no un teléfono real**.

**También recorrido después:** T8 con Rosa (registrar a Marcos Díaz: confirma que quedó «Sin asignar» para la coordinación y lo lista en «Registrados hoy»), crear un motivo de ausencia y abrir la fusión de duplicados. En esa pantalla se encontró y corrigió que proponía conservar la ficha vacía en lugar de la que ya está en un grupo.

**No se recorrió:** la prueba de roles con Sofía, usuarios y auditoría, alta de un líder nuevo y el cambio de umbral de alertas, y todo en teléfono real. Lo que dice la tabla de roles (D) sigue sin comprobarse salvo que Laura ve solo los grupos de su red y Juan solo los suyos.

**Dónde se atoraría un líder nuevo** (observado, no medido con personas):
- La tarea se crea desde el perfil con «Dejar un recordatorio» (antes había que ir a «Agregar una nota» y cambiar el selector a «Tarea»). Cambiado el 2026-11-01: **no se ha probado con ningún líder todavía**; la tarjeta A5 mide si se encuentra.
- La página del link dice «Entrar a SG Admin» pero no indica con qué cuenta (el token no lo permite). Corregido el 2026-11-01: el aviso al asignar responsable en Casos («Responsable asignado.») y la etiqueta «Sin reunión» en la lista de Asistencia.

### Primera sesión real: Andrea Solís (taller)

Primera persona real con la tarjeta A (taller). Lo que observó quien conducía y lo que se hizo:

| Tarea | Qué pasó | Causa | Cambio |
|---|---|---|---|
| 1 Pasar lista | Fue a **Gente** a buscar dónde registrar y volvió a Hoy, donde encontró «Pasar lista». | La tarea decía «quién vino» (sin «lista» ni «asistencia»); para un líder, «quién vino» son personas. | Ninguno todavía: es **una** persona. Si dos o más hacen lo mismo, replantear el menú. |
| 2 A quién llamar | Bien. | — | — |
| 3 Dejar constancia | Registró la llamada como **nota**. | En el perfil el tipo «Llamada» estaba en un selector escondido que por defecto dice «Nota». Una nota **no cuenta como contacto** en Alertas. | Botones visibles «Registrar una llamada» y «Registrar una visita» en el perfil. |
| 5 Tarea vencida | Tocó la tarea **en el perfil** y no pasó nada; la completó desde Hoy. | En el perfil las tareas eran tarjetas sin acciones. | «Completar» y «Posponer» en las tareas pendientes del perfil. |
| 7 Invitado | No terminó. Tocó su nombre en Pasar lista (no hacía nada), lo encontró en Gente y no halló dónde volverlo miembro. «Grupo Taller 1 (miembro)» le hizo creer que ya lo era. | El nombre en Pasar lista no era enlace; el perfil escribía «(miembro)» para un invitado (error); «Convertir a miembro» solo estaba en la pantalla Miembros, sin ruta desde el perfil. | Nombre en Pasar lista lleva al perfil; el perfil dice «(invitado)» y trae «Convertir a miembro»; Gente muestra «Invitado». |

Las tareas 4 y 6 no se reportaron.

### Ruta de aprendizaje (para el taller C)
Orden que construye de lo conocido a lo nuevo. Cada paso es un flujo; no pases al siguiente hasta que todos lo logren.

**Líder de célula:** entrar (F14) → pasar lista y «No hubo reunión» (F1) → ver quién necesita atención y registrar un contacto (F2) → crear y completar una tarea (F3) → mirar un perfil y dejar una nota (F5) → agregar una persona y un invitado, convertirlo a miembro (F4) → dejar a alguien como responsable (F6).

**Líder de red / coordinación:** lo anterior en lo que aplique → panel de red (F7) → grupos en silencio (F8) → tablero de nuevos (F9) → decidir un cierre (F10).

**Equipo de seguimiento:** entrar → registrar una decisión nueva (F12) → ver su caso en el tablero (F9).

**Administración:** prueba E completa.

Lo que **no** enseña esta ruta, porque el demo no lo trae: sugerencias de membresía con aprobación (F11) y completar perfil al primer acceso (F15). Si el piloto los va a usar, hay que añadirlos en una sesión aparte.

## 4. Escenarios por tipo de prueba

### A. Sesión moderada
Usa el guion tal cual: T1–T9 con Juan, Laura y Rosa. Ahí ya está la hoja de registro y cómo interpretar resultados.

Escenarios que **no cubre** el guion y que conviene añadir en una segunda ronda:

| Escenario (se lee tal cual) | Cuenta | Éxito |
|---|---|---|
| «Hay una persona de tu grupo que lleva varias semanas faltando y quieres que alguien de seguimiento formal la atienda.» | Juan | Abre el seguimiento desde Alertas y llega al caso |
| «Isabel ya terminó casi todo su proceso. Averigua si ya se puede cerrar y qué falta.» | Pedro | Encuentra qué falta (lecciones) sin ayuda |
| «Ana Torres llegó de la papeleta y nadie la atiende. Deja a alguien a cargo.» | Laura | La asigna desde «Sin asignar» |
| «Pedro pidió cerrar el seguimiento de Miguel Ortiz. Revísalo y decide.» | Laura | Aprueba (con motivo) o devuelve con nota |

Más escenarios de líder de célula:

| Escenario | Cuenta | Éxito |
|---|---|---|
| «Tomás Herrera viene al grupo pero aún no es miembro. Encuéntralo y conviértelo en miembro.» | Juan | Lo convierte sin duplicarlo (F4) |
| «Quieres que alguien se registre desde su teléfono, sin cuenta. Comparte el enlace de tu grupo.» | Juan | Encuentra el enlace de alta pública en el panel del grupo (F13); pide a alguien que lo abra y se registre |

### B. Ejercicio autónomo (hoja de 5 tareas)
Una hoja por rol, con las tareas redactadas igual que en el guion y una casilla «lo logré / me atoré / no supe». Al final tres preguntas: qué fue lo más confuso, si lo usarías cada semana y cuánto trabajo extra sientes. Sugerencia para líderes de célula: T1, T3, T4, T5, T7 (las más frecuentes en la vida real).

Registra además **dónde** abandonaron: sin supervisor, eso es lo único que puedes saber. Pide que lo anoten en una frase.

### C. Taller en vivo
Orden propuesto (60–90 min):
1. Cinco minutos: para qué sirve el sistema, sin demostración de pantallas.
2. Ejercicio 1: cada quien entra con su link y toma asistencia (T1).
3. Ejercicio 2: Alertas y registrar un contacto (T3, T4).
4. Ejercicio 3: crear una persona nueva en su grupo (T7).
5. Descanso y preguntas abiertas.
6. Ejercicio 4 (solo líderes de red): cumplimiento por grupo (T9).

Quien guía no clica por ellos; recorre las mesas y anota las dudas **textuales** que se repiten. Si 3 personas preguntan lo mismo, es un problema de diseño, no de capacitación.

### D. Prueba de roles
Misma lista para cada cuenta; marca lo que ve y puede hacer:

| Comprobar | Juan | Pedro | Laura | Rosa | Sofía | Admin |
|---|---|---|---|---|---|---|
| Ve y pasa lista a sus grupos | ✔ | ✔ | por red | — | los suyos | todos |
| Ve grupos de la otra red | ✘ | ✘ | ✘ | ✘ | ✘ | ✔ |
| Registra una decisión nueva | — | — | ✔ | ✔ (sin asignar) | — | ✔ |
| Asigna responsable / aprueba cierres | ✘ | ✘ | ✔ | ✘ | ✘ | ✔ |
| Entra a `/admin` | ✘ | ✘ | ✘ | ✘ | ✘ | ✔ |
| Ve «Tu equipo» en Hoy (líderes bajo su cargo) | ✘ | ✘ | ✔ | ✘ | no verificado | solo si lidera grupos con subgrupos |
| Ve y responde «Por aprobar» | ✘ | ✘ | ✔ | ✘ | no verificado | ✔ |

Esta tabla es lo que **debería** pasar según el diseño; si algo no coincide, es un hallazgo (de permisos o de la tabla). Verifícala antes con una persona del equipo, no con un líder.

### E. Prueba de configuración (admin)
Escenarios con `admin@example.com`:

1. «Cambia a 3 las ausencias seguidas que se consideran riesgo y ve cuánta gente queda en alerta.» → `/admin/alerts`.
2. «Elige a qué proceso van los seguimientos que se abren desde Alertas.» → misma pantalla.
3. «Agrega un motivo de ausencia nuevo, "Transporte".» → `/admin/absence-reasons`.
4. «Dos fichas son la misma persona. Únelas sin perder sus notas.» → `/admin/people`, Carlos Ramirez.
5. «Da de alta a un líder nuevo con su cuenta y ponlo a cargo de un grupo.» → `/admin/users` y `/admin/groups`.
6. «Agrega una etapa nueva al proceso de nuevos creyentes y un requisito de cierre.» → `/admin/consolidation`.

Observa si recurre al menú correcto a la primera: en particular si encuentra el proceso de ausencias en «Configuración de alertas».

### F. Seguimiento en el tiempo
No es una sesión: es medir uso. Con datos reales, cada semana:
- Cuántos grupos pasaron lista (el panel de red ya lo muestra).
- Cuántas alertas se atendieron (contacto registrado) frente a las que se dejaron.
- Cuántos seguimientos abiertos llevan más de 14 días sin contacto.

Una llamada corta de 10 minutos a 3 líderes a las dos semanas vale más que cualquier encuesta.

## 5. Qué preguntar siempre

Las siete preguntas finales del guion (§4) sirven para todos los tipos. Añade, para B y C: *«¿Qué hiciste cuando no supiste qué tocar?»* — la respuesta dice más que el botón que no encontraron.

## 6. Qué hacer con los resultados

Usa la tabla de interpretación y la escala de gravedad del guion (§5 y §6). Resumen de prioridad:

1. Lo que fallan 2 o más personas, o la gravedad 3–4: se corrige antes de la siguiente ronda.
2. Palabras que usaron distinto a las del sistema: anótalas literales; son candidatas a renombrar (ver `VOCABULARIO_PROPUESTO.md`).
3. «Es mucho trabajo» al registrar un contacto o una tarea: es el riesgo central del proyecto. Simplificar antes de abrir el piloto.
4. Registra los cambios en `docs/UX_ANALISIS.md`.
