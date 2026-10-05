# F18 — Invitar usuarios y dar permisos

- **Actor:** administrador.
- **Pantalla:** `/admin/users`.

## Flujo: invitar
1. **Invitar usuario.**
2. El modal ofrece **primero vincular una ficha existente**; solo si no existe, crear una nueva.
3. Se envía el enlace mágico al correo (F14).

## Qué ve la tabla
Rol, alcance y persona vinculada por fila; resalta los **usuarios sin ficha**.

## Alternativas
- La tabla marca a los usuarios **suspendidos** (no pueden entrar), pero esta pantalla no tiene una acción para suspender o reactivar: hoy se hace fuera de la interfaz. Candidato a mejora.
- Un administrador técnico sin ficha puede operar el dominio, pero no la interfaz (necesita nombre para mostrarse).

## Código
`lib/sg_admin_web/live/admin_users_live.ex`, `admin_people_helpers.ex`, `lib/sg_admin/accounts/` (`invite_user/3`).
