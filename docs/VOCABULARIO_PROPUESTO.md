# Vocabulario propuesto para el líder

**Estado: aplicado** (en líderes y en `/admin`), con estas decisiones: *ruta* → **proceso**, *etapa* → **paso**, *caso* → **seguimiento**, y se conserva **responsable** (no "encargado"). El rol "Captura" del equipo pasó a **Registro**. Los textos de seguimiento de nuevos hablan el idioma del diseño del sistema (máquina de estados), no el del líder. Esta tabla propone equivalencias para la **interfaz de líderes** (`/consolidation`, caso, captura). Los nombres internos (módulos, rutas URL, atributos) no cambian, según la regla de identificadores en inglés.

Marca cada fila con ✔ (aceptar), ✎ (cambiar por otra palabra) o ✘ (dejar como está) y aplico todo en una pasada.

| Hoy se dice | Propuesta | Por qué | Dónde aparece |
|---|---|---|---|
| Consolidación (nav, pantallas) | **Seguimiento de nuevos** | Ya lo usé en el botón de Gente; describe lo que hace el líder, no el método. | Sidebar, Gente, tablero |
| Tablero de consolidación | **Seguimiento de nuevos** | Igual. | `/consolidation` |
| Ruta (de seguimiento) | **Proceso** *(alternativa: Camino)* | "Ruta" suena a transporte; "proceso" es lo que la persona recorre. | Selector del tablero, admin |
| Etapa | **Paso** | Más simple y coloquial. | Columnas, caso, admin |
| Caso | **Seguimiento** *(una persona en seguimiento)* | "Caso" suena clínico/legal. | Tarjetas, detalle, mensajes |
| Capturar decisión | **Registrar nueva decisión** | "Capturar" es jerga de sistemas. | Botón y pantalla de captura |
| Sin responsable | **Sin encargado** | "Encargado" es el término natural en una iglesia. | Filtros, tarjetas |
| Responsable | **Encargado** | Igual. | Caso, perfil, alertas |
| Proponer cierre | **Pedir cierre** | Verbo directo. | Detalle del caso |
| Cierre solicitado | **Cierre pendiente de aprobar** | Dice quién tiene la pelota. | Filtro del tablero |
| Aprobar cierre | **Aprobar cierre** | Se entiende. Sin cambio. | |
| Devolver al responsable | **Devolver al encargado** | Coherencia con el cambio anterior. | |
| Cerrar por excepción | **Cerrar sin completar** | Dice qué ocurre realmente. | Detalle del caso |
| Requisitos de cierre | **Qué falta para cerrar** | Lenguaje de tarea, no de norma. | Detalle del caso, admin |
| Equipo de consolidación | **Equipo de seguimiento** | Coherencia. | Admin |
| Registrar contacto | *(sin cambio)* | Ya es claro. | Alertas |
| En riesgo → Necesitan atención | *(ya aplicado en Gente)* | | Gente |

## Alcance del cambio
- Solo textos visibles (`.ex` de LiveViews y componentes) y los tests que los aserten.
- La pantalla de **administración** puede conservar el vocabulario técnico si prefieres; lo marcaría como segunda pasada.
- Los textos que ya existen en datos (nombres de rutas/etapas que el admin escribió) no se tocan.

## Preguntas abiertas
1. ¿"Proceso" o "Camino" para *ruta*? (o dejar "Ruta" si ya lo usan en la iglesia).
2. ¿"Encargado" es la palabra que usan, o dicen "responsable", "pastor", "tutor"?
3. ¿Aplico también en `/admin` o solo en el área de líderes?
