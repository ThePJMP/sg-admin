# F15 — Completar el perfil (onboarding)

- **Actor:** usuario que entra por primera vez sin ficha.
- **Pantalla:** `/onboarding` (`OnboardingLive`). Cualquier ruta autenticada redirige aquí hasta tener ficha.

## Flujo principal
1. Ve **Completa tu perfil**.
2. Llena **Nombre(s)** y **Apellido paterno** (obligatorios); opcionales: apellido materno, fecha de nacimiento, ocupación, teléfono y domicilio.
3. **Continuar** lleva a Hoy.

## Alternativas
- **¿No eres tú? Cerrar sesión.**
- Si ya tiene ficha, redirige a Hoy.

## Oportunidad
Es el único onboarding que existe. No hay guía de primera vez por rol (mejora #11 de `UX_ANALISIS.md`).

## Código
`lib/sg_admin_web/live/onboarding_live.ex`, `live_user_auth.ex` (`:ensure_profile`).
