drop policy if exists vehicle_intake_events_advisor_read_own on public.vehicle_intake_technician_events;
create policy vehicle_intake_events_advisor_read_own
on public.vehicle_intake_technician_events
for select to authenticated
using (exists (
  select 1 from public.vehicle_intakes i
  where i.id=vehicle_intake_technician_events.vehicle_intake_id
    and i.received_by=(select auth.uid())
));

revoke all on function public.set_external_part_ordered(uuid,text,boolean,numeric,timestamptz) from public,anon;
grant execute on function public.set_external_part_ordered(uuid,text,boolean,numeric,timestamptz) to authenticated;
