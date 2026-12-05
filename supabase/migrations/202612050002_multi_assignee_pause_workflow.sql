alter table public.tasks add column if not exists pause_reason text;
alter table public.tasks drop constraint if exists tasks_status_check;
alter table public.tasks add constraint tasks_status_check check (status = any (array['todo','doing','paused','done']));

create table if not exists public.task_assignees (
  task_id uuid not null references public.tasks(id) on delete cascade,
  employee_id uuid not null references public.profiles(id) on delete cascade,
  assigned_at timestamptz not null default now(),
  primary key (task_id, employee_id)
);
alter table public.task_assignees enable row level security;

insert into public.task_assignees(task_id,employee_id)
select id,assignee_id from public.tasks where assignee_id is not null
on conflict do nothing;

drop policy if exists "task assignees visible to assigned employee or admin" on public.task_assignees;
create policy "task assignees visible to assigned employee or admin"
 on public.task_assignees for select to authenticated
 using (employee_id=(select auth.uid()) or public.is_admin());
drop policy if exists "admin manages task assignees" on public.task_assignees;
create policy "admin manages task assignees"
 on public.task_assignees for all to authenticated
 using (public.is_admin()) with check (public.is_admin());

drop policy if exists "admin sees all tasks employee sees assigned" on public.tasks;
create policy "admin sees all tasks employee sees assigned"
 on public.tasks for select to authenticated
 using (
   public.is_admin()
   or assignee_id=(select auth.uid())
   or exists(select 1 from public.task_assignees a where a.task_id=tasks.id and a.employee_id=(select auth.uid()))
 );

create table if not exists public.task_status_history (
  id bigint generated always as identity primary key,
  task_id uuid not null references public.tasks(id) on delete cascade,
  changed_by uuid not null references public.profiles(id),
  old_status text,
  new_status text not null,
  reason text,
  changed_at timestamptz not null default now()
);
alter table public.task_status_history enable row level security;
drop policy if exists "task history visible to admin or assigned employee" on public.task_status_history;
create policy "task history visible to admin or assigned employee"
 on public.task_status_history for select to authenticated
 using (
   public.is_admin()
   or changed_by=(select auth.uid())
   or exists(select 1 from public.task_assignees a where a.task_id=task_status_history.task_id and a.employee_id=(select auth.uid()))
 );

drop function if exists public.update_task_status(uuid,text);
create function public.update_task_status(p_task_id uuid,p_status text,p_pause_reason text default null)
returns void language plpgsql security definer set search_path=public
as $$
declare old_value text;
begin
 if auth.uid() is null then raise exception 'Bạn cần đăng nhập.'; end if;
 if p_status not in ('todo','doing','paused','done') then raise exception 'Trạng thái không hợp lệ.'; end if;
 if p_status='paused' and nullif(btrim(p_pause_reason),'') is null then raise exception 'Vui lòng nhập lý do tạm dừng.'; end if;
 select status into old_value from public.tasks where id=p_task_id;
 if not found then raise exception 'Không tìm thấy công việc.'; end if;
 update public.tasks t set status=p_status,
   pause_reason=case when p_status='paused' then btrim(p_pause_reason) else null end,
   updated_at=now()
 where t.id=p_task_id and (
   public.is_admin()
   or t.assignee_id=auth.uid()
   or exists(select 1 from public.task_assignees a where a.task_id=t.id and a.employee_id=auth.uid())
 );
 if not found then raise exception 'Bạn không có quyền cập nhật công việc này.'; end if;
 insert into public.task_status_history(task_id,changed_by,old_status,new_status,reason)
 values(p_task_id,auth.uid(),old_value,p_status,case when p_status='paused' then btrim(p_pause_reason) else null end);
end;
$$;
revoke all on function public.update_task_status(uuid,text,text) from public,anon;
grant execute on function public.update_task_status(uuid,text,text) to authenticated;
