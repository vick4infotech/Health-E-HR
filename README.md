# Health E-HR

Healthnomics employee operations PWA — development MVP, not yet approved for live HR use.

## Run
1. Create a Supabase project and apply `supabase/migrations/001_initial.sql` using the SQL editor.
2. Disable public sign-ups in Authentication. Configure custom SMTP, a six-digit email OTP template using {{ .Token }}, 600-second expiry, resend throttling and session policy.
3. Create users in Auth as an administrator and insert matching profiles (see setup.sql.example). Do not use real employee information until privacy and security approval.
4. Copy .env.example to .env.local and populate your project's URL and publishable/anon key (never the service role key).
5. Run npm install, npm run dev. For deployment npm run build; serve dist on HTTPS with a root URL and SPA fallback.
6. Place the supplied, unmodified logo at public/logo.png and approved app icons at public/icon-192.png and public/icon-512.png. The current interface falls back to the brand name if the artwork is missing.

## Implemented
React/TypeScript, Vite, self-hosted Lato via Fontsource, Tailwind CSS, Motion, Recharts dependency; responsive dashboard, OTP auto-submit, personal attendance with server timestamps and break tracking, scoped staff/tasks/teams, task creation and completion, checklist items, correction request and review, CSV exports, light/dark mode, basic PWA manifest and offline fallback.

## Assumptions
Africa/Lagos; work schedule and office coordinates are not configured. Palette from supplied proposed brand guide: #2C5B31 #009D30 #70A936 #FAA954. Dark forest is used for action text contrast. Public repository: do not commit secrets, employee data, or internal operational files.

## Not production-ready
No provisioned Supabase instance or SMTP yet. Auth invite onboarding is manual; first admin must be bootstrapped by trusted DB operator. Additional OTP lockouts, session revocation, attachment storage, recurring tasks, notifications, PDF/XLSX exports, realtime shared checklists, offline punch queue, geofencing, full audit review, manager sign-off, schedules, holiday calculations and end-to-end RLS tests are outstanding. No live deployment is included. Run tests on isolated dummy accounts before launch.
