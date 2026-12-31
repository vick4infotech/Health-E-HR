-- 003: structured attendance amendments and repeating checklist assignments.
alter table public.corrections add column requested_in timestamptz,add column requested_out timestamptz,add column requested_mode text check(requested_mode in ('Office','Remote','Field')),add column original_record jsonb,add column resulting_record jsonb;
create function public.submit_amendment(p_record uuid,p_in timestamptz,p_out timestamptz,p_mode text,p_reason text) returns uuid language plpgsql security definer set search_path='' as $$
declare cid uuid;old public.attendance%rowtype;begin
 if not public.is_active() then raise exception 'Access denied';end if;
 if p_in is null or p_out is null or p_out<=p_in or p_out>now() or p_in<now()-interval '365 days' or p_mode not in ('Office','Remote','Field') or length(trim(p_reason)) not between 1 and 2000 then raise exception 'Invalid requested times or reason';end if;
 if p_record is not null then select * into old from public.attendance where id=p_record and person_id=auth.uid();if not found then raise exception 'Access denied';end if;end if;
 insert into public.corrections(person_id,attendance_id,reason,requested_in,requested_out,requested_mode,original_record) values(auth.uid(),p_record,trim(p_reason),p_in,p_out,p_mode,case when p_record is null then null else to_jsonb(old) end) returning id into cid;
 insert into public.notifications(person_id,title,body) select distinct p.id,'Attendance correction requested','A request awaits review' from public.profiles p where p.active and p.id<>auth.uid() and (p.role='admin' or exists(select 1 from public.teams t join public.profiles a on a.team_id=t.id where t.manager_id=p.id and a.id=auth.uid()));
 insert into public.audit_log(actor,action,target) values(auth.uid(),'correction.submitted',cid);return cid;
end$$;
create function public.decide_amendment(p_id uuid,p_decision text) returns void language plpgsql security definer set search_path='' as $$
declare c public.corrections%rowtype;old public.attendance%rowtype;updated public.attendance%rowtype;begin
 select * into c from public.corrections where id=p_id for update;
 if c.id is null or c.status<>'pending' or c.person_id=auth.uid() or not public.can_manage(c.person_id) then raise exception 'Access denied';end if;
 if p_decision not in ('approved','rejected') then raise exception 'Invalid decision';end if;
 if p_decision='approved' then
  if c.requested_in is null or c.requested_out is null or c.requested_out<=c.requested_in or c.requested_out>now() then raise exception 'Request lacks valid timestamps';end if;
  perform 1 from public.profiles where id=c.person_id for update;
  if c.attendance_id is not null then
   select * into old from public.attendance where id=c.attendance_id and person_id=c.person_id for update;
   if not found or to_jsonb(old) is distinct from c.original_record then raise exception 'Original record changed; submit a new request';end if;
   if old.break_started is not null or old.break_seconds>extract(epoch from c.requested_out-c.requested_in) then raise exception 'Break records need separate review';end if;
  end if;
  if exists(select 1 from public.attendance a where a.person_id=c.person_id and a.id is distinct from c.attendance_id and a.clock_in<c.requested_out and coalesce(a.clock_out,'infinity'::timestamptz)>c.requested_in) then raise exception 'Requested times overlap another attendance session';end if;
  if c.attendance_id is null then insert into public.attendance(person_id,clock_in,clock_out,work_mode) values(c.person_id,c.requested_in,c.requested_out,c.requested_mode) returning * into updated;
  else update public.attendance set clock_in=c.requested_in,clock_out=c.requested_out,work_mode=c.requested_mode where id=c.attendance_id returning * into updated;end if;
 end if;
 update public.corrections set status=p_decision,reviewed_by=auth.uid(),reviewed_at=now(),resulting_record=case when p_decision='approved' then to_jsonb(updated) else null end where id=p_id;
 insert into public.notifications(person_id,title,body) values(c.person_id,'Attendance correction '||p_decision,c.reason);
 insert into public.audit_log(actor,action,target,detail) values(auth.uid(),'correction.decided',p_id,jsonb_build_object('decision',p_decision,'before',c.original_record,'after',case when p_decision='approved' then to_jsonb(updated) else null end));
end$$;
-- Prevent legacy approval from bypassing the amended-record workflow.
create or replace function public.review_correction(p_id uuid,p_decision text) returns void language plpgsql security definer set search_path='' as $$begin perform public.decide_amendment(p_id,p_decision);end$$;
create table public.checklist_templates(id uuid primary key default gen_random_uuid(),title text not null,items text[] not null,created_by uuid not null references public.profiles(id),created_at timestamptz not null default now());
create table public.template_assignments(id uuid primary key default gen_random_uuid(),template_id uuid not null references public.checklist_templates(id),person_id uuid not null references public.profiles(id),assigned_by uuid not null references public.profiles(id),repeat_rule text not null check(repeat_rule in ('once','daily','weekly','monthly')),next_due timestamptz,active boolean not null default true);
alter table public.checklist_templates enable row level security;
alter table public.template_assignments enable row level security;
revoke all on public.checklist_templates,public.template_assignments from anon,authenticated;
grant select on public.checklist_templates,public.template_assignments to authenticated;
create policy templates_read on public.checklist_templates for select to authenticated using(public.is_active() and (public.is_admin() or created_by=auth.uid()));
create policy assignments_read on public.template_assignments for select to authenticated using(public.can_read(person_id));
create function public.create_template(p_title text,p_items text[]) returns uuid language plpgsql security definer set search_path='' as $$
declare tid uuid;item text;begin
 if not public.is_admin() and not exists(select 1 from public.profiles where id=auth.uid() and role='manager' and active) then raise exception 'Access denied';end if;
 if length(trim(p_title)) not between 1 and 250 or coalesce(cardinality(p_items),0) not between 1 and 100 then raise exception 'Invalid template';end if;
 foreach item in array p_items loop if length(trim(item)) not between 1 and 500 then raise exception 'Invalid item';end if;end loop;
 insert into public.checklist_templates(title,items,created_by) values(trim(p_title),p_items,auth.uid()) returning id into tid;return tid;
end$$;
create function public.assign_template(p_template uuid,p_person uuid,p_repeat text) returns uuid language plpgsql security definer set search_path='' as $$
declare template public.checklist_templates%rowtype;aid uuid;begin
 if not public.can_manage(p_person) or not exists(select 1 from public.profiles where id=p_person and active) then raise exception 'Access denied';end if;
 select * into template from public.checklist_templates where id=p_template and (public.is_admin() or created_by=auth.uid());
 if not found or p_repeat not in ('once','daily','weekly','monthly') then raise exception 'Invalid assignment';end if;
 perform public.add_task(template.title,'Checklist template',p_person,now()+interval '1 day','Medium',template.items);
 insert into public.template_assignments(template_id,person_id,assigned_by,repeat_rule,next_due,active) values(p_template,p_person,auth.uid(),p_repeat,case p_repeat when 'daily' then now()+interval '1 day' when 'weekly' then now()+interval '1 week' when 'monthly' then now()+interval '1 month' else null end,p_repeat<>'once') returning id into aid;return aid;
end$$;
-- Service-only recurring job. Invoke on a trusted schedule, never from browsers.
create function public.run_due_templates() returns int language plpgsql security definer set search_path='' as $$
declare a public.template_assignments%rowtype;tpl public.checklist_templates%rowtype;tid uuid;item text;n int:=0;begin
 for a in select * from public.template_assignments where active and next_due<=now() order by next_due limit 100 for update skip locked loop
  if not exists(select 1 from public.profiles where id=a.person_id and active) or not exists(select 1 from public.profiles p where p.id=a.assigned_by and p.active and (p.role='admin' or (p.role='manager' and exists(select 1 from public.teams t join public.profiles x on x.team_id=t.id where t.manager_id=p.id and x.id=a.person_id and p.team_id=t.id)))) then update public.template_assignments set active=false where id=a.id;continue;end if;
  select * into tpl from public.checklist_templates where id=a.template_id;
  insert into public.tasks(title,description,assignee_id,created_by,deadline,priority) values(tpl.title,'Recurring checklist',a.person_id,a.assigned_by,now()+interval '1 day','Medium') returning id into tid;
  foreach item in array tpl.items loop insert into public.checklist_items(task_id,title) values(tid,item);end loop;
  update public.template_assignments set next_due=now()+case a.repeat_rule when 'daily' then interval '1 day' when 'weekly' then interval '1 week' else interval '1 month' end where id=a.id;
  n:=n+1;
 end loop;return n;
end$$;
revoke execute on function public.submit_amendment(uuid,timestamptz,timestamptz,text,text),public.decide_amendment(uuid,text),public.create_template(text,text[]),public.assign_template(uuid,uuid,text),public.run_due_templates() from public,anon,authenticated;
grant execute on function public.submit_amendment(uuid,timestamptz,timestamptz,text,text),public.decide_amendment(uuid,text),public.create_template(text,text[]),public.assign_template(uuid,uuid,text) to authenticated;
grant execute on function public.run_due_templates() to service_role;
