-- Apply in a new Supabase project. Never expose service-role credentials.
create table public.teams(id uuid primary key default gen_random_uuid(),name text not null unique,manager_id uuid);
create table public.profiles(id uuid primary key references auth.users(id) on delete restrict,name text not null,role text not null default 'staff' check(role in('staff','manager','admin')),team_id uuid references public.teams(id),active boolean not null default true);
alter table public.teams add foreign key(manager_id) references public.profiles(id);
create table public.attendance(id uuid primary key default gen_random_uuid(),person_id uuid not null references public.profiles(id),clock_in timestamptz not null default now(),clock_out timestamptz,work_mode text not null check(work_mode in('Office','Remote','Field')),break_started timestamptz,break_seconds integer not null default 0 check(break_seconds>=0),check(clock_out is null or clock_out>=clock_in));
create unique index attendance_one_open on public.attendance(person_id) where clock_out is null;
create table public.tasks(id uuid primary key default gen_random_uuid(),title text not null,description text not null default '',assignee_id uuid not null references public.profiles(id),created_by uuid not null references public.profiles(id),deadline timestamptz,priority text not null check(priority in('Low','Medium','High','Urgent')),status text not null default 'To do' check(status in('To do','In progress','In review','Completed')),created_at timestamptz not null default now(),completed_at timestamptz);
create table public.checklist_items(id uuid primary key default gen_random_uuid(),task_id uuid not null references public.tasks(id) on delete cascade,title text not null,done_at timestamptz,done_by uuid references public.profiles(id));
create table public.corrections(id uuid primary key default gen_random_uuid(),person_id uuid not null references public.profiles(id),attendance_id uuid references public.attendance(id),reason text not null,status text not null default 'pending' check(status in('pending','approved','rejected')),created_at timestamptz not null default now(),reviewed_by uuid references public.profiles(id),reviewed_at timestamptz);
create table public.audit_log(id bigint generated always as identity primary key,actor uuid,action text not null,target uuid,created_at timestamptz not null default now(),detail jsonb not null default '{}'::jsonb);
-- Permission helpers bypass recursive RLS only for scoped boolean checks.
create function public.is_active() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.profiles p where p.id=auth.uid() and p.active)$$;
create function public.is_admin() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.profiles p where p.id=auth.uid() and p.active and p.role='admin')$$;
create function public.can_manage(target uuid) returns boolean language sql stable security definer set search_path='' as $$select public.is_admin() or exists(select 1 from public.profiles m join public.profiles p on p.team_id=m.team_id where m.id=auth.uid() and m.active and m.role='manager' and p.id=target and m.team_id is not null)$$;
create function public.can_read(target uuid) returns boolean language sql stable security definer set search_path='' as $$select public.is_active() and (auth.uid()=target or public.can_manage(target))$$;
alter table public.profiles enable row level security;
alter table public.teams enable row level security;
alter table public.attendance enable row level security;
alter table public.tasks enable row level security;
alter table public.checklist_items enable row level security;
alter table public.corrections enable row level security;
alter table public.audit_log enable row level security;
create policy profiles_read on public.profiles for select to authenticated using(public.can_read(id));
create policy teams_read on public.teams for select to authenticated using(public.is_active() and (public.is_admin() or id in(select team_id from public.profiles where id=auth.uid())));
create policy attendance_read on public.attendance for select to authenticated using(public.can_read(person_id));
create policy tasks_read on public.tasks for select to authenticated using(public.can_read(assignee_id));
create policy items_read on public.checklist_items for select to authenticated using(exists(select 1 from public.tasks t where t.id=task_id));
create policy corrections_read on public.corrections for select to authenticated using(public.can_read(person_id));
create policy audit_read on public.audit_log for select to authenticated using(public.is_admin());
revoke all on public.profiles,public.teams,public.attendance,public.tasks,public.checklist_items,public.corrections,public.audit_log from anon,authenticated;
grant select on public.profiles,public.teams,public.attendance,public.tasks,public.checklist_items,public.corrections,public.audit_log to authenticated;
create function public.punch(p_action text,p_mode text default 'Office') returns void language plpgsql security definer set search_path='' as $$
declare a public.attendance%rowtype; uid uuid:=auth.uid(); ts timestamptz:=clock_timestamp();
begin
 perform 1 from public.profiles where id=uid and active for update;
 if not found then raise exception 'Account inactive'; end if;
 select * into a from public.attendance where person_id=uid and clock_out is null for update;
 if p_action='in' then
  if a.id is not null then raise exception 'Already clocked in';end if;
  if p_mode not in('Office','Remote','Field') then raise exception 'Invalid work mode';end if;
  insert into public.attendance(person_id,clock_in,work_mode) values(uid,ts,p_mode) returning * into a;
 elsif a.id is null then raise exception 'Clock in first';
 elsif p_action='start_break' and a.break_started is null then update public.attendance set break_started=ts where id=a.id;
 elsif p_action='end_break' and a.break_started is not null then update public.attendance set break_seconds=break_seconds+greatest(0,extract(epoch from ts-a.break_started)::int),break_started=null where id=a.id;
 elsif p_action='out' then update public.attendance set clock_out=ts,break_seconds=break_seconds+coalesce(greatest(0,extract(epoch from ts-a.break_started)::int),0),break_started=null where id=a.id;
 else raise exception 'Invalid attendance action';end if;
 insert into public.audit_log(actor,action,target) values(uid,'attendance.'||p_action,a.id);
end$$;
create function public.add_task(p_title text,p_description text,p_assignee uuid,p_deadline timestamptz,p_priority text,p_items text[]) returns uuid language plpgsql security definer set search_path='' as $$
declare tid uuid; item text;
begin
 if not public.can_read(p_assignee) or not exists(select 1 from public.profiles where id=p_assignee and active) then raise exception 'Access denied';end if;
 if length(trim(p_title)) not between 1 and 250 or length(coalesce(p_description,''))>10000 or coalesce(cardinality(p_items),0)>100 then raise exception 'Invalid task details';end if;
 insert into public.tasks(title,description,assignee_id,created_by,deadline,priority) values(trim(p_title),coalesce(p_description,''),p_assignee,auth.uid(),p_deadline,p_priority) returning id into tid;
 foreach item in array coalesce(p_items,array[]::text[]) loop
  if length(trim(item)) not between 1 and 500 then raise exception 'Invalid checklist item';end if;
  insert into public.checklist_items(task_id,title) values(tid,trim(item));
 end loop;
 insert into public.audit_log(actor,action,target) values(auth.uid(),'task.created',tid);return tid;
end$$;
create function public.toggle_item(p_id uuid,p_done boolean) returns void language plpgsql security definer set search_path='' as $$
declare t public.tasks%rowtype;
begin select tasks.* into t from public.tasks join public.checklist_items i on i.task_id=tasks.id where i.id=p_id for update of tasks;
 if t.id is null or not public.can_read(t.assignee_id) or t.status='Completed' then raise exception 'Access denied or task completed';end if;
 update public.checklist_items set done_at=case when p_done then now() else null end,done_by=case when p_done then auth.uid() else null end where id=p_id;
 update public.tasks set status='In progress' where id=t.id and status='To do';
 insert into public.audit_log(actor,action,target) values(auth.uid(),'checklist.updated',p_id);
end$$;
create function public.complete_task(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare t public.tasks%rowtype;
begin select * into t from public.tasks where id=p_id for update;
 if t.id is null or not public.can_read(t.assignee_id) then raise exception 'Access denied';end if;
 if exists(select 1 from public.checklist_items where task_id=p_id and done_at is null) then raise exception 'Complete all checklist items first';end if;
 if t.status='Completed' then return;end if;
 update public.tasks set status='Completed',completed_at=now() where id=p_id;
 insert into public.audit_log(actor,action,target) values(auth.uid(),'task.completed',p_id);
end$$;
create function public.request_correction(p_attendance uuid,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare cid uuid;
begin if not public.is_active() then raise exception 'Access denied';end if;
 if length(trim(p_reason)) not between 1 and 2000 then raise exception 'A reason is required';end if;
 if p_attendance is not null and not exists(select 1 from public.attendance where id=p_attendance and person_id=auth.uid()) then raise exception 'Access denied';end if;
 insert into public.corrections(person_id,attendance_id,reason) values(auth.uid(),p_attendance,trim(p_reason)) returning id into cid;
 insert into public.audit_log(actor,action,target) values(auth.uid(),'correction.requested',cid);
end$$;
create function public.review_correction(p_id uuid,p_decision text) returns void language plpgsql security definer set search_path='' as $$
declare c public.corrections%rowtype;
begin select * into c from public.corrections where id=p_id for update;
 if c.id is null or c.person_id=auth.uid() or not public.can_manage(c.person_id) or c.status<>'pending' then raise exception 'Access denied or request already decided';end if;
 if p_decision not in('approved','rejected') then raise exception 'Invalid decision';end if;
 update public.corrections set status=p_decision,reviewed_by=auth.uid(),reviewed_at=now() where id=p_id;
 insert into public.audit_log(actor,action,target,detail) values(auth.uid(),'correction.reviewed',p_id,jsonb_build_object('decision',p_decision));
 -- Approval records the decision only. Actual amended punches require future audited workflow.
end$$;
create function public.create_team(p_name text) returns void language plpgsql security definer set search_path='' as $$
declare tid uuid;begin if not public.is_admin() then raise exception 'Access denied';end if;
 if length(trim(p_name)) not between 1 and 100 then raise exception 'Invalid team name';end if;
 insert into public.teams(name) values(trim(p_name)) returning id into tid;
 insert into public.audit_log(actor,action,target) values(auth.uid(),'team.created',tid);
end$$;
create function public.move_person(p_id uuid,p_team uuid) returns void language plpgsql security definer set search_path='' as $$
declare previous uuid;begin if not public.is_admin() then raise exception 'Access denied';end if;
 select team_id into previous from public.profiles where id=p_id for update;if not found then raise exception 'Person not found';end if;
 update public.profiles set team_id=p_team where id=p_id;
 insert into public.audit_log(actor,action,target,detail) values(auth.uid(),'person.moved',p_id,jsonb_build_object('from',previous,'to',p_team));
end$$;
-- Default function EXECUTE grants are removed from anonymous/public; RPCs require auth.
revoke execute on function public.is_active(),public.is_admin(),public.can_manage(uuid),public.can_read(uuid),public.punch(text,text),public.add_task(text,text,uuid,timestamptz,text,text[]),public.toggle_item(uuid,boolean),public.complete_task(uuid),public.request_correction(uuid,text),public.review_correction(uuid,text),public.create_team(text),public.move_person(uuid,uuid) from public,anon;
grant execute on function public.is_active(),public.is_admin(),public.can_manage(uuid),public.can_read(uuid),public.punch(text,text),public.add_task(text,text,uuid,timestamptz,text,text[]),public.toggle_item(uuid,boolean),public.complete_task(uuid),public.request_correction(uuid,text),public.review_correction(uuid,text),public.create_team(text),public.move_person(uuid,uuid) to authenticated;
