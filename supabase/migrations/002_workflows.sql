-- Migration 002: management, notifications, announcements, task sign-off.
-- Requires 001_initial.sql. Apply only to a test project first.
alter table public.tasks add column needs_signoff boolean not null default false;
alter table public.tasks add column repeat_rule text check(repeat_rule in ('daily','weekly','monthly'));
create table public.org_settings(id int primary key check(id=1),work_start time not null default '08:00',work_end time not null default '17:00',grace_minutes int not null default 10 check(grace_minutes between 0 and 120),work_days int[] not null default array[1,2,3,4,5],timezone text not null default 'Africa/Lagos');
insert into public.org_settings(id) values(1);
create table public.announcements(id uuid primary key default gen_random_uuid(),title text not null,body text not null,team_id uuid references public.teams(id),created_by uuid not null references public.profiles(id),created_at timestamptz not null default now());
create table public.notifications(id uuid primary key default gen_random_uuid(),person_id uuid not null references public.profiles(id),title text not null,body text not null,created_at timestamptz not null default now(),read_at timestamptz);
create table public.task_comments(id uuid primary key default gen_random_uuid(),task_id uuid not null references public.tasks(id) on delete cascade,author_id uuid not null references public.profiles(id),body text not null,created_at timestamptz not null default now());
alter table public.org_settings enable row level security;
alter table public.announcements enable row level security;
alter table public.notifications enable row level security;
alter table public.task_comments enable row level security;
revoke all on public.org_settings,public.announcements,public.notifications,public.task_comments from anon,authenticated;
grant select on public.org_settings,public.announcements,public.notifications,public.task_comments to authenticated;
create policy settings_read on public.org_settings for select to authenticated using(public.is_active());
create policy announcements_read on public.announcements for select to authenticated using(public.is_active() and (team_id is null or public.is_admin() or team_id in(select p.team_id from public.profiles p where p.id=auth.uid())));
create policy notifications_read on public.notifications for select to authenticated using(public.is_active() and person_id=auth.uid());
create policy comments_read on public.task_comments for select to authenticated using(exists(select 1 from public.tasks t where t.id=task_id));
-- Only designated managers can manage the team, not any user with a manager role.
create or replace function public.can_manage(target uuid) returns boolean language sql stable security definer set search_path='' as $$select public.is_admin() or exists(select 1 from public.profiles m join public.teams t on t.manager_id=m.id join public.profiles p on p.team_id=t.id where m.id=auth.uid() and m.active and m.role='manager' and m.team_id=t.id and p.id=target)$$;
create function public.set_manager(p_team uuid,p_manager uuid) returns void language plpgsql security definer set search_path='' as $$
begin if not public.is_admin() then raise exception 'Access denied';end if;
 if p_manager is not null and not exists(select 1 from public.profiles where id=p_manager and active and role='manager' and team_id=p_team) then raise exception 'Select an active manager from this team';end if;
 update public.teams set manager_id=p_manager where id=p_team;if not found then raise exception 'Team not found';end if;
 insert into public.audit_log(actor,action,target,detail) values(auth.uid(),'team.manager',p_team,jsonb_build_object('manager',p_manager));
end$$;
create or replace function public.move_person(p_id uuid,p_team uuid) returns void language plpgsql security definer set search_path='' as $$
declare previous uuid;begin if not public.is_admin() then raise exception 'Access denied';end if;
 select team_id into previous from public.profiles where id=p_id for update;if not found then raise exception 'Person not found';end if;
 update public.teams set manager_id=null where manager_id=p_id and id is distinct from p_team;
 update public.profiles set team_id=p_team where id=p_id;
 insert into public.audit_log(actor,action,target,detail) values(auth.uid(),'person.moved',p_id,jsonb_build_object('from',previous,'to',p_team));
end$$;
create function public.set_active(p_id uuid,p_active boolean) returns void language plpgsql security definer set search_path='' as $$
begin if not public.is_admin() or p_id=auth.uid() then raise exception 'Access denied';end if;
 update public.profiles set active=p_active where id=p_id;if not found then raise exception 'Employee not found';end if;
 if not p_active then update public.teams set manager_id=null where manager_id=p_id;end if;
 insert into public.audit_log(actor,action,target,detail) values(auth.uid(),'person.active',p_id,jsonb_build_object('active',p_active));
 -- RLS blocks inactive accounts on subsequent requests; Auth-level revocation must be configured separately.
end$$;
create function public.save_schedule(p_start time,p_end time,p_grace int,p_days int[]) returns void language plpgsql security definer set search_path='' as $$
begin if not public.is_admin() then raise exception 'Access denied';end if;
 if p_start is null or p_end is null or p_end<=p_start or p_grace not between 0 and 120 or coalesce(cardinality(p_days),0)=0 or not p_days <@ array[0,1,2,3,4,5,6] then raise exception 'Invalid schedule';end if;
 update public.org_settings set work_start=p_start,work_end=p_end,grace_minutes=p_grace,work_days=p_days where id=1;
 insert into public.audit_log(actor,action) values(auth.uid(),'schedule.updated');
end$$;
create function public.post_announcement(p_title text,p_body text,p_team uuid) returns void language plpgsql security definer set search_path='' as $$
declare aid uuid;begin if not public.is_admin() then raise exception 'Access denied';end if;
 if length(trim(p_title)) not between 1 and 150 or length(trim(p_body)) not between 1 and 5000 then raise exception 'Invalid announcement';end if;
 insert into public.announcements(title,body,team_id,created_by) values(trim(p_title),trim(p_body),p_team,auth.uid()) returning id into aid;
 insert into public.notifications(person_id,title,body) select id,'Announcement',trim(p_title) from public.profiles where active and (p_team is null or team_id=p_team);
 insert into public.audit_log(actor,action,target) values(auth.uid(),'announcement.created',aid);
end$$;
create function public.read_notification(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
begin if not public.is_active() then raise exception 'Access denied';end if;update public.notifications set read_at=coalesce(read_at,now()) where id=p_id and person_id=auth.uid();end$$;
create function public.notify_task_insert() returns trigger language plpgsql security definer set search_path='' as $$begin if new.assignee_id<>new.created_by then insert into public.notifications(person_id,title,body) values(new.assignee_id,'Task assigned',new.title);end if;return new;end$$;
create trigger task_assigned after insert on public.tasks for each row execute function public.notify_task_insert();
create function public.comment_task(p_id uuid,p_body text) returns void language plpgsql security definer set search_path='' as $$
declare t public.tasks%rowtype;begin select * into t from public.tasks where id=p_id;
 if t.id is null or not public.can_read(t.assignee_id) then raise exception 'Access denied';end if;
 if length(trim(p_body)) not between 1 and 5000 then raise exception 'Invalid comment';end if;
 insert into public.task_comments(task_id,author_id,body) values(p_id,auth.uid(),trim(p_body));
 insert into public.notifications(person_id,title,body) select distinct id,'Task comment',t.title from public.profiles where id in(t.assignee_id,t.created_by) and id<>auth.uid() and active;
end$$;
create function public.set_task_signoff(p_id uuid,p_required boolean) returns void language plpgsql security definer set search_path='' as $$
declare t public.tasks%rowtype;begin select * into t from public.tasks where id=p_id for update;
 if t.id is null or not public.can_manage(t.assignee_id) or t.status not in ('To do','In progress') then raise exception 'Access denied';end if;
 update public.tasks set needs_signoff=p_required where id=p_id;
 insert into public.audit_log(actor,action,target) values(auth.uid(),'task.signoff_setting',p_id);
end$$;
create or replace function public.complete_task(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare t public.tasks%rowtype;begin select * into t from public.tasks where id=p_id for update;
 if t.id is null or not public.can_read(t.assignee_id) then raise exception 'Access denied';end if;
 if t.status in ('Completed','In review') then return;end if;
 if exists(select 1 from public.checklist_items where task_id=p_id and done_at is null) then raise exception 'Complete all checklist items first';end if;
 update public.tasks set status=case when t.needs_signoff then 'In review' else 'Completed' end,completed_at=case when t.needs_signoff then null else now() end where id=p_id;
 if t.needs_signoff then insert into public.notifications(person_id,title,body) select distinct p.id,'Task needs review',t.title from public.profiles p where p.active and p.id<>t.assignee_id and (p.role='admin' or exists(select 1 from public.teams tm join public.profiles a on a.team_id=tm.id where a.id=t.assignee_id and tm.manager_id=p.id));end if;
 insert into public.audit_log(actor,action,target) values(auth.uid(),'task.submitted',p_id);
end$$;
create or replace function public.toggle_item(p_id uuid,p_done boolean) returns void language plpgsql security definer set search_path='' as $$
declare t public.tasks%rowtype;begin select tasks.* into t from public.tasks join public.checklist_items i on i.task_id=tasks.id where i.id=p_id for update of tasks;
 if t.id is null or not public.can_read(t.assignee_id) or t.status not in ('To do','In progress') then raise exception 'Access denied or task locked';end if;
 update public.checklist_items set done_at=case when p_done then now() else null end,done_by=case when p_done then auth.uid() else null end where id=p_id;
 update public.tasks set status='In progress' where id=t.id and status='To do';
 insert into public.audit_log(actor,action,target) values(auth.uid(),'checklist.updated',p_id);
end$$;
create function public.review_task(p_id uuid,p_approve boolean,p_comment text) returns void language plpgsql security definer set search_path='' as $$
declare t public.tasks%rowtype;begin select * into t from public.tasks where id=p_id for update;
 if t.id is null or not public.can_manage(t.assignee_id) or t.assignee_id=auth.uid() or t.status<>'In review' then raise exception 'Access denied';end if;
 if not p_approve and coalesce(length(trim(p_comment)),0)=0 then raise exception 'A return reason is required';end if;
 if length(coalesce(p_comment,''))>5000 then raise exception 'Comment too long';end if;
 if length(trim(coalesce(p_comment,'')))>0 then insert into public.task_comments(task_id,author_id,body) values(p_id,auth.uid(),trim(p_comment));end if;
 update public.tasks set status=case when p_approve then 'Completed' else 'In progress' end,completed_at=case when p_approve then now() else null end where id=p_id;
 insert into public.notifications(person_id,title,body) values(t.assignee_id,case when p_approve then 'Task approved' else 'Task returned' end,t.title);
 insert into public.audit_log(actor,action,target,detail) values(auth.uid(),'task.review',p_id,jsonb_build_object('approved',p_approve));
end$$;
revoke execute on function public.set_manager(uuid,uuid),public.set_active(uuid,boolean),public.save_schedule(time,time,int,int[]),public.post_announcement(text,text,uuid),public.read_notification(uuid),public.comment_task(uuid,text),public.set_task_signoff(uuid,boolean),public.review_task(uuid,boolean,text),public.notify_task_insert() from public,anon,authenticated;
grant execute on function public.set_manager(uuid,uuid),public.set_active(uuid,boolean),public.save_schedule(time,time,int,int[]),public.post_announcement(text,text,uuid),public.read_notification(uuid),public.comment_task(uuid,text),public.set_task_signoff(uuid,boolean),public.review_task(uuid,boolean,text) to authenticated;
