# F17 — Personas: detectar duplicados y fusionar

- **Actor:** administrador.
- **Pantallas:** `/admin/people`, `/admin/people/merge/:a/:b`.

## Flujo principal
1. En `/admin/people`, buscar a la persona. Las fichas con el mismo teléfono quedan marcadas **Duplicado** (también aparecen en "Cosas que arreglar").
2. Tocar **Comparar** para ver las dos fichas lado a lado con los mismos datos.
3. Elegir cuál se conserva y confirmar. El historial de la otra se mueve a la elegida y la origen queda **archivada**.

## Crear una ficha sin duplicar
**Nueva persona** primero **busca**; solo ofrece "Crear ficha de «X»" cuando no hay coincidencias.

## Límite
Si cualquiera de las dos fichas tiene un usuario vinculado, la fusión se bloquea (no está diseñado qué credencial sobrevive).

## Código
`lib/sg_admin_web/live/admin_people_live.ex`, `admin_merge_live.ex`, `lib/sg_admin/profile_merge.ex`.
