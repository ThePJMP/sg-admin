# Plan — Mensaje sugerido con IA (AI for Church Hackathon 2026)

**Objetivo:** en la pantalla de un caso de seguimiento, el líder toca «Sugerir mensaje»
y Claude redacta un WhatsApp personal y cálido para la persona que dejó de venir,
usando lo que sg-admin ya sabe. El líder **lo revisa, lo edita y decide** si lo envía.
La IA sugiere; la persona decide.

**Categoría:** Cuidado y comunidad.
**Entrega:** viernes 27 nov, 11:59 PM ET (misma hora en Cancún).

---

## 1. Alcance

**Entra**
- Botón «Sugerir mensaje» en el `ContactPanel` **solo cuando hay `follow_up_case`**
  (pantalla del caso). Hoy y Alertas quedan igual.
- Borrador editable + «Otra versión» + «Abrir en WhatsApp» con el texto editado.
- Al abrir WhatsApp se anota la `Activity` `:message` como hoy, con el cuerpo
  `WhatsApp (sugerido con IA) · <texto final>` y ligada al caso.
- Si no hay `ANTHROPIC_API_KEY`, el botón no aparece y todo funciona como antes.

**No entra (después del hackathon)**
- Envío automático por API de WhatsApp.
- Sugerencias en Hoy / Alertas / ficha de persona.
- Plantillas configurables por organización.

---

## 2. Diseño técnico

```
CaseLive ──► ContactPanel (live_component)
                 │ "suggest"  → start_async(:draft)
                 ▼
         SgAdmin.FollowUp.MessageDraft
           ├─ build_context(case)   (puro, datos mínimos)
           └─ generate(context, opts)
                 ▼
         SgAdmin.AI.Client (behaviour)
           └─ SgAdmin.AI.Anthropic (Req → POST /v1/messages)
```

### 2.1 `SgAdmin.AI.Client` / `SgAdmin.AI.Anthropic`
- `@callback complete(system :: String.t(), user :: String.t(), opts) :: {:ok, String.t()} | {:error, term()}`
- Implementación con `Req` (ya es dependencia). Headers `x-api-key`,
  `anthropic-version: 2023-06-01`. Modelo configurable, `max_tokens` ~300,
  `receive_timeout` 15 s, sin reintentos.
- Config en `runtime.exs`: `:sg_admin, :ai, api_key: System.get_env("ANTHROPIC_API_KEY"), model: System.get_env("ANTHROPIC_MODEL", "<default>")`.
- Tests con `Req.Test` (`plug:` inyectado por config en `test.exs`), sin red.
- `SgAdmin.AI.enabled?/0` → `api_key` presente.

### 2.2 `SgAdmin.FollowUp.MessageDraft`
- `build_context(follow_up)` → mapa **mínimo, por lista blanca** (solo se envían
  los campos listados aquí; cualquier campo nuevo requiere cambiar código y test):
  - **Quién:** nombre de pila de la persona; `minor?` (bandera derivada de
    `date_of_birth`, nunca la fecha); `household_role == :child` como apoyo.
  - **Quién escribe:** nombre de pila del responsable y si es su propio líder
    de grupo o alguien del equipo de seguimiento.
  - **Trayectoria:** antigüedad en el grupo (en meses), `member` / `guest`,
    asistencias en las últimas 12 semanas, faltas consecutivas, fecha de la
    última asistencia.
  - **Próxima reunión:** día y hora del `Event` recurrente del grupo o el
    próximo evento puntual (título + fecha).
  - **Cómo llegó:** `CaseSource.name` y `FollowUpTrack.name`.
  - **Caso:** nombre y `kind` de la etapa actual.
  - **Contacto previo (sin texto):** nº de intentos sin respuesta, último canal
    y fecha del último contacto.
  - **Motivos de ausencia:** solo los cinco estándar del catálogo; cualquier
    motivo personalizado se envía como «Otro».
  - **Nunca:** teléfono, apellidos, dirección, fecha de nacimiento, correo,
    ocupación, nombres de la familia, notas libres (`Activity.body`,
    `source_note`, `closure_note`, `absence_reason_note`).

#### Capas de privacidad
El filtrado se hace **en código antes de armar el prompt**: lo que entra al
prompt ya salió del servidor, así que pedirle al modelo que «ignore» datos no
protege nada.
1. **Lista blanca** en `build_context` (arriba). Es la protección principal.
2. **Saneador** (`SgAdmin.AI.Scrub`) sobre los textos que sí viajan (nombre del
   grupo, título del evento, nombres de etapa/fuente): reemplaza teléfonos,
   correos y URLs por `[omitido]`.
3. **Reglas de salida en el prompt:** no nombrar el motivo de ausencia (con
   «Enfermedad» solo un genérico «espero que estés bien»), no inferir ni
   inventar, no mencionar «sistema», «alertas» ni «faltas». Si `minor?`, tono
   apropiado para un menor.
4. **Revisión de la respuesta:** si el texto trae un teléfono, un correo o los
   apellidos de la persona, se descarta y se muestra el error.
5. **El líder revisa siempre** antes de enviar.
- `generate(follow_up, opts)` → `{:ok, texto}` | `{:error, motivo}`:
  - Prompt de sistema fijo en español: cálido, breve (≤ 2–3 oraciones,
    tope 320 caracteres), sin culpa ni presión, sin mencionar «sistema»,
    «alertas» ni «faltas registradas», sin inventar hechos, tutea.
  - Post-proceso: `String.trim`, quitar comillas envolventes, rechazar vacío,
    recortar al tope.
  - `opts[:variant]` para «Otra versión» (pide un enfoque distinto).

### 2.3 UI (`ContactPanel`)
- Nuevo asign `:draft` (`nil | :loading | {:ok, texto} | {:error, texto}`).
- Evento `"suggest"` → `start_async`; `handle_async` llena el borrador.
- Vista: `<textarea>` editable, botones «Otra versión», «Abrir en WhatsApp»,
  «Cancelar». Texto pequeño: «Sugerido con IA. Revísalo antes de enviarlo.»
- `ContactLinks.whatsapp_text(phone, text)` — nuevo, codifica texto libre.
- Rate limit con `SgAdmin.RateLimiter` existente: p. ej. 20 sugerencias/hora por usuario.
- Error/timeout → mensaje: «No pude sugerir un mensaje ahora. Usa la plantilla.»

### 2.4 Autorización
- El botón vive dentro de `CaseLive`, que ya verifica que el actor puede ver el caso.
- `MessageDraft.prepare/2` primero lee el caso **con el actor**
  (`FollowUp.get_follow_up_case/2`): si no puede verlo, no hay sugerencia. Las
  lecturas siguientes son internas (`authorize?: false`) pero acotadas a esa
  persona, su grupo y ese caso, y pasan por la lista blanca.

---

## 3. Tests (se escriben **antes** del código)

| # | Archivo | Qué prueba |
|---|---|---|
| T1 | `test/sg_admin_web/contact_links_test.exs` | `whatsapp_text/2` codifica acentos, saltos de línea y `&`; usa solo dígitos del teléfono |
| T2 | `test/sg_admin/ai/anthropic_test.exs` | arma la petición (URL, headers, modelo, system/user); parsea `content[0].text`; 4xx/5xx → `{:error, _}`; timeout → `{:error, :timeout}` |
| T3 | `test/sg_admin/ai_test.exs` | `enabled?/0` falso sin llave, verdadero con llave |
| T4 | `test/sg_admin/follow_up/message_draft_test.exs` | `build_context` devuelve exactamente las llaves de la lista blanca: trayectoria, próxima reunión, cómo llegó, contacto previo, quién escribe, `minor?` |
| T4b | mismo | motivo personalizado → «Otro»; `minor?` verdadero/falso según la fecha, sin exponer la fecha |
| T5 | mismo | `generate` recorta espacios/comillas, aplica tope de 320, vacío → `{:error, :empty}`, error del cliente se propaga |
| T6 | mismo | **prueba canario:** el fixture lleva marcadores únicos en teléfono, apellidos, dirección, correo, ocupación, notas, `source_note` y `absence_reason_note`; se captura el cuerpo HTTP enviado con `Req.Test` y ningún marcador aparece |
| T6b | `test/sg_admin/ai/scrub_test.exs` | el saneador quita teléfonos (varios formatos), correos y URLs; deja el texto normal intacto |
| T6c | `message_draft_test.exs` | una respuesta del modelo con teléfono, correo o apellidos → `{:error, :unsafe_output}` |
| T7 | `test/sg_admin_web/live/case_live_test.exs` | sin llave: no hay botón «Sugerir mensaje» |
| T8 | mismo | con stub: tocar «Sugerir mensaje» muestra el borrador en el `textarea` |
| T9 | mismo | editar el texto cambia el `href` de WhatsApp; tocarlo crea `Activity :message` ligada al caso con «sugerido con IA» |
| T10 | mismo | error del cliente → aviso y la plantilla sigue disponible |
| T11 | mismo | «Otra versión» vuelve a llamar al cliente con `variant` |
| T12 | mismo | rate limit: la llamada 21 en la hora muestra aviso y no llama al cliente |

---

## 4. Calendario

| Día | Trabajo |
|---|---|
| Dom 22 | Plan (este documento) ✔ |
| Lun 23 | Tests T1–T12 en rojo |
| Mar 24 | Cliente Anthropic + `MessageDraft` (T1–T6 en verde) |
| Mié 25 | UI en `ContactPanel` (T7–T12 en verde), prueba manual con datos demo |
| Jue 26 | Deploy, llave en producción, grabar video (≤ 5 min) |
| Vie 27 | Descripción del proyecto y envío **antes de la noche** |

## 5. Para el demo y la descripción
- Historia de una persona: falta dos semanas → alerta → caso → «Sugerir mensaje»
  → el líder ajusta una palabra → WhatsApp → contacto anotado.
- Separar explícitamente lo construido del 30 oct al 27 nov: los 102 commits de
  AbsenceBoard / alertas / panel de contacto / línea de tiempo + esta función.
- Mencionar privacidad: datos mínimos, nada se envía sin que el líder lo revise.

## 6. Decisiones
- **D1 — Notas libres:** ✔ No se envían. Solo datos estructurados + motivos de
  ausencia (catálogo). T4/T6 verifican que ninguna nota llegue al prompt.
- **D2 — Modelo:** ✔ Sonnet por defecto (`claude-sonnet-5-5`), configurable con
  `ANTHROPIC_MODEL`.
