-- CRITICAL fix, found by the 2026-12-16 daily audit: get_job_schedule(p_job_no) was
-- missed by every earlier lockdown pass (11-19, 12-08, 12-14) and still took zero
-- auth check, even though its sibling action on the same admin Manual Assign screen
-- (manual_assign) is already token-gated. Anyone with the bare anon key could call
-- it directly and read any job's full process/sequence schedule.
--
-- The original body lives only in an untracked local migration file (01-09, never
-- committed to this repo) and the `epbl` schema is invisible to the CLI/service_role
-- (see project_epbl_job_architecture notes), so rather than guess at reproducing the
-- body by hand, the original function is renamed to a "_impl" function (body/behavior
-- completely untouched) and a new token-checking wrapper takes over the public name.
-- Idempotent: safe to re-run if applied twice.

do $$
begin
  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'epbl' and p.proname = 'get_job_schedule'
      and pg_get_function_identity_arguments(p.oid) = 'p_job_no text'
  ) then
    alter function epbl.get_job_schedule(p_job_no text) rename to _get_job_schedule_impl;
  end if;
end $$;

revoke all on function epbl._get_job_schedule_impl(text) from anon, authenticated;

create or replace function epbl.get_job_schedule(p_job_no text, p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;
  return epbl._get_job_schedule_impl(p_job_no);
end $$;
grant execute on function epbl.get_job_schedule(text, text) to anon, authenticated;
