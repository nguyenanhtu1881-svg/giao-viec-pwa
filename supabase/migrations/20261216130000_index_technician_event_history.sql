-- Speed up the technician's per-vehicle work-time history query.
-- The PWA filters events by technician, then by the technician's active vehicle
-- assignments, and orders the result chronologically for timer reconstruction.
create index if not exists vehicle_intake_technician_events_technician_created_idx
  on public.vehicle_intake_technician_events (technician_id, created_at, id)
  include (vehicle_intake_id, event_type);
