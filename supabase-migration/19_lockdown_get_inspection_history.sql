-- CRITICAL fix, found by the 2026-12-18 daily audit: get_inspection_history(p_job_no)
-- had no p_admin_token check, same bug class as the 5 prior recurrences (Faults 2/4 ->
-- 11-19 -> 12-08 -> 12-14 -> 12-16's get_job_schedule). Dead in the current index.html
-- (RPC_MAP entry only, zero call sites) but still fixed regardless, since the anon key
-- could call it directly either way and it exposes a job's inspection history.
--
-- Same rename-to-"_impl" + token-checking wrapper pattern as every prior fix in this
-- series (original body lives only in an untracked, never-committed local migration
-- file, and the `epbl` schema is invisible to the CLI/service_role). Idempotent.

do $$
begin
  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'epbl' and p.proname = 'get_inspection_history'
      and pg_get_function_identity_arguments(p.oid) = 'p_job_no text'
  ) then
    alter function epbl.get_inspection_history(p_job_no text) rename to _get_inspection_history_impl;
  end if;
end $$;

revoke all on function epbl._get_inspection_history_impl(text) from anon, authenticated;

create or replace function epbl.get_inspection_history(p_job_no text, p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;
  return epbl._get_inspection_history_impl(p_job_no);
end $$;
grant execute on function epbl.get_inspection_history(text, text) to anon, authenticated;
