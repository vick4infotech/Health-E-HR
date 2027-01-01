# Health E-HR

Healthnomics employee operations PWA. Development release 0.3.0; not production approved.

## Setup
1. Create a test Supabase project; run migrations 001, 002, then 003 in order (then any later migration in numeric order).
2. Disable public signup. Configure custom SMTP, email OTP template with {{ .Token }}, six-digit tokens, 600-second expiry, appropriate rate limits and session settings. Set the application's Site URL and allowed redirects. Use dummy users first.
3. Bootstrap the first admin in Supabase Auth and profiles using setup.sql.example. Deploy invite-staff Edge Function with APP_ORIGIN set to the actual HTTPS application origin. Never expose service-role credentials.
4. Copy .env.example to .env.local, set URL and public anon key. Run npm install and npm run build, then npm run dev. Host dist at the root of an HTTPS origin.
5. The supplied logo and install icons are in public/. Confirm brand and schedule with HR. No employee data or credentials belong in this public repository.

## Implemented in code
Responsive staff home, attendance RPC with server timestamps, breaks, history, audited correction requests with preserved original and amended timestamps, individual task creation, checklists, comments and sign-off, team scope, administrator invitations, team manager selection, moving and deactivating staff, reusable checklist templates and recurring job, provisional schedule, announcements, in-app notifications, audit trail, scoped report preview and CSV/XLSX/PDF exports, basic PWA offline fallback. RLS and restricted RPCs are included. Deactivation blocks data access but does not revoke Auth tokens.

## Remaining and verification
A provisioned Supabase project, SMTP delivery, production hosting, end-to-end tests, deployment security review and backup setup are not available here. The repository includes CI build checks; do not treat unrun checks as passed. Pending: geofence/offline queued punches, shared/repeating standalone tasks, attachments, task board/calendar, real-time sync, scheduled email/push reminders, full attendance metrics and schedule/holiday enforcement, session revocation and exact OTP lockout policies. PDF exports use the app icon when available. No production data until approval.

## Vercel preview
Import the repository root as Vite. Build with npm run build and serve dist. Without configuration only the setup notice appears. To enable login set VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY (public browser key only) before building, then redeploy and update the allowed origin in Supabase. Use synthetic data for testing.
