-- Require a password change after an administrator issues a temporary password.
alter table public.profiles
  add column if not exists must_change_password boolean not null default false;

comment on column public.profiles.must_change_password is
  'When true, the signed-in employee must replace the administrator-issued temporary password before using the workspace.';
