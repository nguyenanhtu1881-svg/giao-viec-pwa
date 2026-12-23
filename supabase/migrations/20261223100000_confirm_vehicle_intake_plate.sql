-- Advisor-confirmed plate corrections from OCR; retain an auditable before/after history.
begin;

create table if not exists public.vehicle_intake_plate_changes (
  id uuid primary key default gen_random_uuid(),
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  old_plate_number text not null,
  new_plate_number text not null,
  changed_by uuid not null references public.profiles(id),
  changed_by_name text not null,
  changed_at timestamptz not null default now(),
  constraint vehicle_intake_plate_changes_different check (old_plate_number <> new_plate_number)
);

create index if not exists vehicle_intake_plate_changes_vehicle_changed_idx
  on public.vehicle_intake_plate_changes(vehicle_intake_id, changed_at desc);

alter table public.vehicle_intake_plate_changes enable row level security;

drop policy if exists "permitted staff read vehicle plate correction history"
  on public.vehicle_intake_plate_changes;
create policy "permitted staff read vehicle plate correction history"
on public.vehicle_intake_plate_changes
for select to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id=(select auth.uid()) and p.active=true
      and (
        p.role='admin'
        or (p.role='employee' and p.work_role='manager')
        or (
          p.role='employee' and p.work_role='intake'
          and exists (
            select 1 from public.vehicle_intakes vi
            where vi.id=vehicle_intake_plate_changes.vehicle_intake_id
              and vi.received_by=(select auth.uid())
          )
        )
      )
  )
);
grant select on public.vehicle_intake_plate_changes to authenticated;
revoke insert, update, delete on public.vehicle_intake_plate_changes from public, anon, authenticated;

create or replace function public.confirm_vehicle_intake_plate(
  p_vehicle_intake_id uuid,
  p_expected_updated_at timestamptz,
  p_plate_number text
) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_compact text := regexp_replace(upper(btrim(coalesce(p_plate_number,''))), '[^A-Z0-9]', '', 'g');
  v_new_plate text;
  v_old_plate text;
  v_actor_name text;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id=v_actor and p.active=true and p.role='employee' and p.work_role='intake'
  ) then
    raise exception 'Không có quyền cập nhật biển số xe.';
  end if;
  if v_compact !~ '^[0-9]{2}[A-Z]{1,2}[0-9]{4,5}$' then
    raise exception 'Biển số đọc được không đúng định dạng. Vui lòng kiểm tra lại.';
  end if;
  if p_expected_updated_at is null then
    raise exception 'Thiếu phiên bản hồ sơ xe.';
  end if;

  v_new_plate := regexp_replace(v_compact, '^([0-9]{2}[A-Z]{1,2})([0-9]{4,5})$', E'\\1-\\2');
  select i.plate_number into v_old_plate
  from public.vehicle_intakes i
  where i.id=p_vehicle_intake_id
    and i.received_by=v_actor
    and i.status<>'closed'
    and i.updated_at=p_expected_updated_at
  for update;

  if not found then
    raise exception 'Dữ liệu xe đã thay đổi hoặc không còn thuộc quyền phụ trách. Vui lòng tải lại.';
  end if;
  if regexp_replace(upper(coalesce(v_old_plate,'')), '[^A-Z0-9]', '', 'g')=v_compact then
    raise exception 'Biển số mới trùng với biển số hiện tại.';
  end if;

  select coalesce(nullif(btrim(p.full_name),''),'Nhân viên')
    into v_actor_name from public.profiles p where p.id=v_actor;

  update public.vehicle_intakes
  set plate_number=v_new_plate, updated_at=clock_timestamp()
  where id=p_vehicle_intake_id;

  insert into public.vehicle_intake_plate_changes(
    vehicle_intake_id,old_plate_number,new_plate_number,changed_by,changed_by_name
  ) values (
    p_vehicle_intake_id,v_old_plate,v_new_plate,v_actor,v_actor_name
  );
end;
$$;

revoke all on function public.confirm_vehicle_intake_plate(uuid,timestamptz,text) from public,anon,authenticated;
grant execute on function public.confirm_vehicle_intake_plate(uuid,timestamptz,text) to authenticated;

commit;
