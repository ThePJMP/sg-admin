# F14 — Registro, acceso y recuperación

- **Actor:** cualquier usuario.
- **Pantallas:** `/sign-in`, `/register`, `/reset`, enlace mágico (`/auth/...`), `/sign-out`.

## Flujo: primer acceso por invitación
1. Un admin invita al usuario (F18); le llega un **enlace mágico** por correo.
2. Al abrirlo entra sin contraseña y, si no tiene ficha, pasa a **Completa tu perfil** (F15).

## Flujo: acceso normal
1. Abrir `/sign-in`, escribir el correo y elegir **Enviarme un enlace de acceso** (o entrar con contraseña si la tiene).
2. Abrir el enlace del correo.

## Alternativas
- **Olvidé mi contraseña:** `/reset`.
- **Salir:** "Salir" en el menú de cuenta (móvil: avatar arriba a la derecha).
- Usuario suspendido: no puede entrar.

## Dependencias
Requiere el mailer real en producción (Resend); en desarrollo el correo se ve en `/dev/mailbox`.

## Código
`lib/sg_admin_web/router.ex`, `auth_overrides.ex`, `auth_text.ex`, `live_user_auth.ex`, `lib/sg_admin/accounts/user.ex`.
