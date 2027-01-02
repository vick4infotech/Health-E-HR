-- The hosted project does not grant automatic Data API access to new tables.
-- invite-staff checks the caller first, then uses the server role for these operations.
grant select (id) on public.teams to service_role;
grant insert (id,name,role,team_id,active) on public.profiles to service_role;
grant insert (actor,action,target) on public.audit_log to service_role;
