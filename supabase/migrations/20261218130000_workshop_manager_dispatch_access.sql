-- Give approved workshop managers the operational dispatch screen and permissions.
-- This role is deliberately separate from Admin: managers can assign/dispatch
-- technicians and view workshop intake data, but cannot manage staff or close
-- exceptional records.

begin;

-- Manager actions are recorded with their own actor role in the audit trail.
alter table public.vehicle_intake_technician_events
  drop constraint if exists vehicle_intake_technician_events_actor_role_check;
alter table public.vehicle_intake_technician_events
  add constraint vehicle_intake_technician_events_actor_role_check
  check (actor_role in ('admin','manager','technician','system'));

create or replace function public.is_active_workshop_manager()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'manager'
  );
$function$;

revoke all on function public.is_active_workshop_manager() from public, anon;
grant execute on function public.is_active_workshop_manager() to authenticated;

drop policy if exists "active workshop managers read vehicle intakes" on public.vehicle_intakes;
create policy "active workshop managers read vehicle intakes"
on public.vehicle_intakes
for select to authenticated
using (public.is_active_workshop_manager());

drop policy if exists "active workshop managers read technician assignments" on public.vehicle_intake_technicians;
create policy "active workshop managers read technician assignments"
on public.vehicle_intake_technicians
for select to authenticated
using (public.is_active_workshop_manager());

drop policy if exists "active workshop managers read technician events" on public.vehicle_intake_technician_events;
create policy "active workshop managers read technician events"
on public.vehicle_intake_technician_events
for select to authenticated
using (public.is_active_workshop_manager());

drop policy if exists "active workshop managers read active technicians" on public.profiles;
create policy "active workshop managers read active technicians"
on public.profiles
for select to authenticated
using (
  public.is_active_workshop_manager()
  and role = 'employee'
  and work_role = 'technician'
  and active = true
);

drop policy if exists "active workshop managers read intake images" on storage.objects;
create policy "active workshop managers read intake images"
on storage.objects
for select to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and public.is_active_workshop_manager()
  and exists (
    select 1 from public.vehicle_intakes i
    where i.image_path = storage.objects.name
  )
);

-- Preserve the existing concurrency-safe implementation while widening only
-- its authorization check. The RPCs remain SECURITY DEFINER and continue to
-- enforce technician, vehicle, lock-order and active-timer invariants.
do $migration$
declare
  v_definition text;
  v_signature regprocedure;
begin
  foreach v_signature in array array[
    'public.replace_vehicle_intake_technicians(uuid,uuid[])'::regprocedure,
    'public.admin_dispatch_vehicle_intake_technicians(uuid,uuid[],boolean)'::regprocedure
  ]
  loop
    v_definition := pg_get_functiondef(v_signature);
    if position('p.role = ''admin'' and p.active = true' in v_definition) = 0 then
      raise exception 'Expected Admin authorization guard was not found in %.', v_signature;
    end if;
    v_definition := replace(
      v_definition,
      'p.role = ''admin'' and p.active = true',
      '(p.role = ''admin'' or (p.role = ''employee'' and p.work_role = ''manager'')) and p.active = true'
    );
    v_definition := replace(
      v_definition,
      'v_actor, ''admin'',',
      'v_actor, case when public.is_admin() then ''admin'' else ''manager'' end,'
    );
    v_definition := replace(
      v_definition,
      'Chỉ Admin đang hoạt động mới được phân công kỹ thuật viên.',
      'Chỉ Quản lý xưởng đang hoạt động mới được phân công kỹ thuật viên.'
    );
    v_definition := replace(
      v_definition,
      'Chỉ Admin đang hoạt động mới được điều động kỹ thuật viên.',
      'Chỉ Quản lý xưởng đang hoạt động mới được điều động kỹ thuật viên.'
    );
    execute v_definition;
  end loop;
end
$migration$;

commit;
