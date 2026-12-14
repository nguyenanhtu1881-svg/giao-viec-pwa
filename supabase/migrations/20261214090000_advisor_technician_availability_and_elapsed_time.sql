-- Advisor-only technician availability and cumulative active-work time.
-- Time is derived from immutable start/resume/pause/completed events, so reloads
-- and device clock changes do not reset the recorded elapsed duration.
create or replace function public.get_advisor_technician_status()
returns table (
  technician_id uuid,
  full_name text,
  availability text,
  active_vehicle_count integer,
  vehicle_summary text,
  active_elapsed_seconds bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role = 'employee'
      and p.active = true
      and p.work_role = 'intake'
  ) then
    raise exception 'Chỉ cố vấn dịch vụ đang hoạt động mới được xem tình trạng kỹ thuật viên.';
  end if;

  return query
  with active_assignments as (
    select a.vehicle_intake_id, a.technician_id, a.status,
           i.plate_number, i.vehicle_model
    from public.vehicle_intake_technicians a
    join public.vehicle_intakes i on i.id = a.vehicle_intake_id
    where a.unassigned_at is null
      and a.status in ('assigned','in_progress','paused')
  ),
  ordered_events as (
    select e.vehicle_intake_id, e.technician_id, e.event_type,
           e.created_at,
           lead(e.event_type) over (
             partition by e.vehicle_intake_id, e.technician_id
             order by e.created_at, e.id
           ) as next_event_type,
           lead(e.created_at) over (
             partition by e.vehicle_intake_id, e.technician_id
             order by e.created_at, e.id
           ) as next_event_at
    from public.vehicle_intake_technician_events e
    join active_assignments a
      on a.vehicle_intake_id = e.vehicle_intake_id
     and a.technician_id = e.technician_id
    where e.event_type in ('started','resumed','paused','completed')
  ),
  elapsed as (
    select oe.vehicle_intake_id, oe.technician_id,
      sum(greatest(0, extract(epoch from (
        coalesce(oe.next_event_at, clock_timestamp()) - oe.created_at
      )))::bigint) as seconds
    from ordered_events oe
    where oe.event_type in ('started','resumed')
      and (oe.next_event_type in ('paused','completed') or oe.next_event_type is null)
    group by oe.vehicle_intake_id, oe.technician_id
  ),
  per_technician as (
    select a.technician_id,
      count(*)::integer as vehicle_count,
      bool_or(a.status = 'in_progress') as is_working,
      bool_or(a.status = 'paused') as is_paused,
      string_agg(
        coalesce(a.plate_number,'Chưa có biển số') || ' · ' ||
        case a.status
          when 'in_progress' then 'Đang làm'
          when 'paused' then 'Tạm dừng'
          else 'Chờ bắt đầu'
        end,
        ', ' order by a.plate_number
      ) as vehicle_summary,
      coalesce(sum(e.seconds),0)::bigint as elapsed_seconds
    from active_assignments a
    left join elapsed e
      on e.vehicle_intake_id = a.vehicle_intake_id
     and e.technician_id = a.technician_id
    group by a.technician_id
  )
  select p.id, coalesce(p.full_name,'Kỹ thuật viên'),
    case
      when coalesce(t.is_working,false) then 'busy'
      when coalesce(t.is_paused,false) then 'paused'
      when coalesce(t.vehicle_count,0) > 0 then 'assigned'
      else 'free'
    end,
    coalesce(t.vehicle_count,0),
    coalesce(t.vehicle_summary,''),
    coalesce(t.elapsed_seconds,0)
  from public.profiles p
  left join per_technician t on t.technician_id = p.id
  where p.role = 'employee'
    and p.work_role = 'technician'
    and p.active = true
  order by p.full_name;
end;
$function$;

revoke all on function public.get_advisor_technician_status() from public, anon;
grant execute on function public.get_advisor_technician_status() to authenticated;
