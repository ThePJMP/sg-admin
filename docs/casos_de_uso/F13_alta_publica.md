# F13 — Alta pública por enlace

- **Actor:** persona sin cuenta (visitante) y el líder que comparte el enlace.
- **Objetivo:** que alguien se registre desde su teléfono y un líder lo contacte.
- **Pantalla:** `/signup/:token` (`SignupLive`), pública.

## Flujo del visitante
1. Abrir el enlace (por QR o mensaje). Ve "Regístrate con {grupo}".
2. Llenar **Nombre**, **Apellido paterno** (obligatorios), **Teléfono**, **¿Cómo nos conociste?** y marcar el consentimiento de fotos y datos.
3. **Enviar.** Ve "¡Gracias por registrarte! Un líder se pondrá en contacto contigo pronto."

## Flujo del líder
1. En el panel del grupo (`/groups/:id/dashboard`) abrir **Enlace de alta pública**.
2. Copiar el enlace, **rotar** el token (invalida el anterior) o **desactivarlo**.
3. Quien se registra entra al proceso predeterminado como invitado (F9).

## Reglas de seguridad
- Token inválido, revocado o de un grupo archivado muestra la misma página neutra (no enumerar).
- Campo trampa (honeypot) y límite de 5 intentos por IP cada 10 minutos; ambos responden con "gracias" sin crear nada.

## Código
`lib/sg_admin_web/live/signup_live.ex`, `live/group_dashboard_live.ex`, `lib/sg_admin/rate_limiter.ex`.
