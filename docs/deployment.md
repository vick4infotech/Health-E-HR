# Deployment and testing

Apply migrations 001, 002, 003, 004 to a clean test Supabase instance. Configure auth and SMTP before inviting employees. For repeating templates enable Supabase Cron and schedule SELECT public.run_due_templates(); from a trusted database scheduler. This processes a limited batch, skips inactive or no-longer-authorized assignments and generates at most one item per due assignment per run. Do not grant this function to browser clients.

Verify with dummy accounts: staff cannot query colleagues or approve requests; managers only manage their designated team; HR can invite and move people. Deactivated profiles must lose access immediately via RLS. Confirm a correction preserves snapshots, rejects stale/overlapping records, and only changes attendance after authorized approval. Test repeating checklists, template access, task review, notifications and report filters. Test SMTP, OTP expiry and rate limits, PDF and XLSX opening, keyboard accessibility and mobile UI. Configure daily backups, restore tests, HR retention, privacy notice, approved logo and app icons.

No live services have been provisioned by this commit. Pending: actual background email/push delivery, exact OTP lockout/session controls, offline punch synchronization and geofence, shared task assignments and attachments, schedule/holiday based attendance analytics, board/calendar, end-to-end live tests and production deployment.

## Local checks and hosted demo

Run `npm ci`, `npm test`, then `npm run build` from the repository root. The test uses a disposable PGlite instance with simulated Auth roles and synthetic UUIDs. It never connects to the hosted database.

The CLI configuration uses localhost for development. For a new hosted test project, apply all four migrations in order. Disable public signup, set the site URL to the final HTTPS origin, and copy supabase/templates/otp.html into the Magic Link email template. Set a six-digit OTP, 600-second expiry and a 60-second resend interval. Configure SMTP for test recipients. Create test users in Auth before substituting their IDs in a private copy of supabase/setup.sql.example.

Set APP_ORIGIN to the exact HTTPS origin without a trailing slash in Edge Function secrets and deploy invite-staff. Keep privileged keys server-side. Use only the public URL and publishable key in the Vite build. Verify a real one-time code and an invitation with authorized test recipients before any rollout.
