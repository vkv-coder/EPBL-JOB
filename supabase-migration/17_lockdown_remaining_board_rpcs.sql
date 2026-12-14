-- CRITICAL fix, found by the 2026-12-14 daily audit: get_today_board(), get_tomorrow_board(),
-- get_week_board(), get_unassigned_today(), and get_workers_by_dept(p_dept) all predate
-- 09_admin_session_lockdown.sql and were never given the p_admin_token check every other
-- admin-facing RPC in this app has. Same bug class as the 11-19/12-08 fixes (admin_jobs,
-- get_all_workers, get_summary, get_pending_inspections, search_jobs, get_worker_board).
-- Live-exploitable with the bare anon key: full job/schedule board data, plus every
-- worker's name + personal mobile number via get_workers_by_dept.
--
-- The original bodies for these five live only in untracked local migration files
-- (01-09, never committed to this repo) and the `epbl` schema is invisible to the
-- CLI/service_role (see project_epbl_job_architecture notes), so rather than guess at
-- reproducing bodies by hand, each original function is renamed to a "_impl" function
-- (body/behavior completely untouched) and a new token-checking wrapper takes over the
-- public name. Idempotent: safe to re-run if applied twice.

do $$
begin
  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'epbl' and p.proname = 'get_today_board'
      and pg_get_function_identity_arguments(p.oid) = ''
  ) then
    alter function epbl.get_today_board() rename to _get_today_board_impl;
  end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'epbl' and p.proname = 'get_tomorrow_board'
      and pg_get_function_identity_arguments(p.oid) = ''
  ) then
    alter function epbl.get_tomorrow_board() rename to _get_tomorrow_board_impl;
  end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'epbl' and p.proname = 'get_week_board'
      and pg_get_function_identity_arguments(p.oid) = ''
  ) then
    alter function epbl.get_week_board() rename to _get_week_board_impl;
  end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'epbl' and p.proname = 'get_unassigned_today'
      and pg_get_function_identity_arguments(p.oid) = ''
  ) then
    alter function epbl.get_unassigned_today() rename to _get_unassigned_today_impl;
  end if;

  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'epbl' and p.proname = 'get_workers_by_dept'
      and pg_get_function_identity_arguments(p.oid) = 'p_dept text'
  ) then
    alter function epbl.get_workers_by_dept(p_dept text) rename to _get_workers_by_dept_impl;
  end if;
end $$;

revoke all on function epbl._get_today_board_impl() from anon, authenticated;
revoke all on function epbl._get_tomorrow_board_impl() from anon, authenticated;
revoke all on function epbl._get_week_board_impl() from anon, authenticated;
revoke all on function epbl._get_unassigned_today_impl() from anon, authenticated;
revoke all on function epbl._get_workers_by_dept_impl(text) from anon, authenticated;

create or replace function epbl.get_today_board(p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;
  return epbl._get_today_board_impl();
end $$;
grant execute on function epbl.get_today_board(text) to anon, authenticated;

create or replace function epbl.get_tomorrow_board(p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;
  return epbl._get_tomorrow_board_impl();
end $$;
grant execute on function epbl.get_tomorrow_board(text) to anon, authenticated;

create or replace function epbl.get_week_board(p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;
  return epbl._get_week_board_impl();
end $$;
grant execute on function epbl.get_week_board(text) to anon, authenticated;

create or replace function epbl.get_unassigned_today(p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;
  return epbl._get_unassigned_today_impl();
end $$;
grant execute on function epbl.get_unassigned_today(text) to anon, authenticated;

create or replace function epbl.get_workers_by_dept(p_dept text, p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;
  return epbl._get_workers_by_dept_impl(p_dept);
end $$;
grant execute on function epbl.get_workers_by_dept(text, text) to anon, authenticated;
