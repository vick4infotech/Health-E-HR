# Pre-production acceptance checklist

Use test accounts only. Verify denied access by calling REST/RPC directly, not just using the UI.

- [ ] Supabase migration applies cleanly in an isolated project.
- [ ] Staff A cannot read another staff member's profile, attendance, tasks or checklist, or assign them a task.
- [ ] Manager cannot view or edit other teams; admin can view all.
- [ ] Anonymous and deactivated accounts cannot read or mutate HR data.
- [ ] Concurrent clock-in calls result in one open session; breaks use server timestamps.
- [ ] Verify OTP sends to invited accounts and auto-submits six digits; test expiry, resend and session revocation.
- [ ] Verify correction decisions and audit records; implement audited amended punch workflow.
- [ ] Run npm run build; inspect responsive UI at 360px and desktop.
- [ ] Verify CSV export scope and spreadsheet formula escaping.
- [ ] Install PWA on Android and iOS after adding approved icons. Verify offline fallback.
- [ ] Complete requirements listed as outstanding in README and approve privacy notice, retention, backups, recovery and security before production.
