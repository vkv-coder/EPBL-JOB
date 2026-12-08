-- CRITICAL fix, found by the 2026-12-08 daily audit: get_summary(),
-- get_pending_inspections(), search_jobs(), and get_worker_board() all
-- predate 09_admin_session_lockdown.sql (originally defined in
-- 04_assignments.sql/05_stamping_inspection.sql/06_boards_reports.sql) and
-- were never given the p_admin_token check every other admin-facing RPC in
-- this app has. Live-probed with the public anon key and no token: all 4
-- returned real data with zero authorization — full job schedule, 2599-row
-- search results with customer names, and every worker's name + personal
-- mobile number. Same bug class as the 2026-11-19 admin_jobs/get_all_workers
-- fix (13_lockdown_admin_jobs_get_all_workers.sql) — these 4 were simply
-- never caught in that earlier sweep since it only covered the two
-- functions that had gone missing/needed restoring at the time, not every
-- zero-arg read RPC from the pre-lockdown era. All 5 admin-screen call
-- sites in index.html (renderAdminMenu, loadInspectBoard, loadWorkerBoard,
-- loadSummary, doSearch) already have currentAdmin.token in scope, same as
-- every other admin-token-requiring call site in the file.

create or replace function epbl.get_pending_inspections(p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;

  return (
    select jsonb_build_object('success', true, 'count', count(*), 'pending', coalesce(jsonb_agg(jsonb_build_object(
      'inspId', insp_id, 'jobNo', job_no, 'seq', seq, 'processName', process_name, 'workerName', worker_name,
      'completedAt', case when completed_at is not null then to_char(completed_at, 'DD/MM/YYYY HH24:MI') else '' end,
      'remarks', coalesce(remarks, '')
    )), '[]'::jsonb))
    from epbl.inspections where result = 'Pending'
  );
end $$;

drop function if exists epbl.get_pending_inspections();
grant execute on function epbl.get_pending_inspections(text) to anon, authenticated;

create or replace function epbl.get_worker_board(p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_now timestamptz := now(); v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;

  return (
    with active_assign as (
      select distinct worker_id, job_no, seq
      from epbl.assignments where status in ('Active', 'Awaiting Inspection')
    ),
    enriched as (
      select a.worker_id, a.job_no, a.seq, s.process_name, s.status, s.plan_start, s.plan_end, s.act_start, s.delay_hrs
      from active_assign a
      join epbl.schedule s on s.job_no = a.job_no and s.seq = a.seq
      where s.process_name <> 'INSPECTION'
    ),
    per_worker as (
      select worker_id, jsonb_agg(jsonb_build_object(
        'jobNo', job_no, 'seq', seq, 'processName', process_name, 'status', status,
        'planStart', to_char(plan_start, 'DD/MM/YYYY HH24:MI'), 'planEnd', to_char(plan_end, 'DD/MM/YYYY HH24:MI'),
        'actStart', case when act_start is not null then to_char(act_start, 'DD/MM/YYYY HH24:MI') else '' end,
        'delayHrs', coalesce(delay_hrs, 0)
      )) as assignments,
      bool_or((status = 'In Progress' and v_now > plan_end) or (status = 'Pending' and v_now > plan_start)) as is_delayed
      from enriched group by worker_id
    )
    select jsonb_build_object('success', true, 'board', coalesce(jsonb_agg(jsonb_build_object(
      'workerId', w.worker_id, 'name', w.name, 'mobile', w.mobile,
      'dept1', w.dept1, 'dept2', coalesce(w.dept2, ''), 'workerStatus', w.status,
      'isFree', pw.worker_id is null, 'isDelayed', coalesce(pw.is_delayed, false),
      'assignments', coalesce(pw.assignments, '[]'::jsonb)
    ) order by coalesce(pw.is_delayed, false) desc, (pw.worker_id is null), w.name), '[]'::jsonb))
    from epbl.workers w
    left join per_worker pw on pw.worker_id = w.worker_id
    where w.status <> 'Inactive'
  );
end $$;

drop function if exists epbl.get_worker_board();
grant execute on function epbl.get_worker_board(text) to anon, authenticated;

create or replace function epbl.get_summary(p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_now timestamptz := now(); v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;

  return (
    with active_seqs as (
      select job_no, seq, manual_assign from epbl.assignments where status in ('Active', 'Awaiting Inspection')
      group by job_no, seq, manual_assign
    ),
    non_manual_max_seq as (
      select job_no, max(seq) as seq from active_seqs where not manual_assign group by job_no
    ),
    active_procs as (
      select a.job_no, jsonb_agg(jsonb_build_object(
        'seq', a.seq, 'procName', coalesce(s.process_name, ''), 'isManual', a.manual_assign,
        'planStart', s.plan_start, 'planEnd', s.plan_end
      ) order by a.seq) as procs
      from active_seqs a
      join epbl.schedule s on s.job_no = a.job_no and s.seq = a.seq
      where s.process_name <> 'INSPECTION'
      group by a.job_no
    ),
    active_plan as (
      select nm.job_no, s.plan_start, s.plan_end
      from non_manual_max_seq nm
      join epbl.schedule s on s.job_no = nm.job_no and s.seq = nm.seq
    ),
    counts as (
      select job_no,
        count(*) filter (where process_name <> 'INSPECTION') as total_work_procs,
        count(*) filter (where process_name <> 'INSPECTION' and status = 'Done') as done_count,
        min(act_start) filter (where process_name <> 'INSPECTION') as first_act_start
      from epbl.schedule group by job_no
    )
    select jsonb_build_object('success', true, 'rows', coalesce(jsonb_agg(jsonb_build_object(
      'jobNo', sm.job_no, 'productType', sm.product_type, 'customer', sm.customer,
      'plannedStart', to_char(sm.planned_start, 'DD/MM/YYYY'), 'plannedEnd', to_char(sm.planned_end, 'DD/MM/YYYY'),
      'actualStart', case when coalesce(sm.actual_start, c.first_act_start) is not null
        then to_char(coalesce(sm.actual_start, c.first_act_start), 'DD/MM/YYYY') else '' end,
      'actualEnd', case when sm.actual_end is not null then to_char(sm.actual_end, 'DD/MM/YYYY') else '' end,
      'standardHrs', coalesce(sm.standard_hrs, 0), 'actualHrs', coalesce(sm.actual_hrs, 0),
      'calendarDays', coalesce(sm.calendar_days, 0), 'delayHrs', coalesce(sm.delay_hrs, 0),
      'status', sm.status,
      'currentSeq', coalesce(nm.seq, 0),
      'totalWorkProcs', coalesce(c.total_work_procs, 0), 'doneCount', coalesce(c.done_count, 0),
      'activeProcs', coalesce(ap.procs, '[]'::jsonb),
      'startDelayText', case
        when coalesce(sm.actual_start, c.first_act_start) is not null and sm.planned_start is not null then
          case
            when (coalesce(sm.actual_start, c.first_act_start)::date - sm.planned_start::date) > 0
              then 'Started ' || (coalesce(sm.actual_start, c.first_act_start)::date - sm.planned_start::date) || ' day(s) late'
            when (coalesce(sm.actual_start, c.first_act_start)::date - sm.planned_start::date) < 0
              then 'Started ' || abs(coalesce(sm.actual_start, c.first_act_start)::date - sm.planned_start::date) || ' day(s) early'
            else ''
          end
        else '' end,
      'delayDays', case
        when coalesce(sm.actual_start, c.first_act_start) is null and sm.planned_start is not null
          then floor(extract(epoch from (v_now - sm.planned_start)) / 86400.0)
        when coalesce(sm.actual_start, c.first_act_start) is not null and ap2.plan_start is not null
          then floor(extract(epoch from (v_now - ap2.plan_start)) / 86400.0)
        else 0 end,
      'delayText', case
        when coalesce(sm.actual_start, c.first_act_start) is null and sm.planned_start is not null
             and floor(extract(epoch from (v_now - sm.planned_start)) / 86400.0) > 0
          then floor(extract(epoch from (v_now - sm.planned_start)) / 86400.0) || ' day(s) late'
        when coalesce(sm.actual_start, c.first_act_start) is not null and ap2.plan_start is not null
             and floor(extract(epoch from (v_now - ap2.plan_start)) / 86400.0) > 0
          then floor(extract(epoch from (v_now - ap2.plan_start)) / 86400.0) || ' day(s) late'
        else '✓ On Time' end
    )), '[]'::jsonb))
    from epbl.summary sm
    left join non_manual_max_seq nm on nm.job_no = sm.job_no
    left join active_procs ap on ap.job_no = sm.job_no
    left join active_plan ap2 on ap2.job_no = sm.job_no
    left join counts c on c.job_no = sm.job_no
  );
end $$;

drop function if exists epbl.get_summary();
grant execute on function epbl.get_summary(text) to anon, authenticated;

create or replace function epbl.search_jobs(p_job_no text, p_status text, p_admin_token text)
returns jsonb language plpgsql security definer set search_path = epbl as $$
declare v_today date := current_date; v_now timestamptz := now(); v_admin_email text;
begin
  v_admin_email := epbl._require_admin(p_admin_token);
  if v_admin_email is null then
    return jsonb_build_object('success', false, 'error', 'Not authorized. Please log in again.');
  end if;

  return (
    with assign_map as (
      select job_no, seq, (array_agg(worker_name order by assigned_at desc))[1] as worker_name
      from epbl.assignments where status in ('Active', 'Awaiting Inspection')
      group by job_no, seq
    ),
    reject_map as (
      select job_no, seq, (array_agg(coalesce(remarks, 'No reason given') order by inspected_at desc))[1] as remark
      from epbl.inspections where result = 'Rejected'
      group by job_no, seq
    ),
    base as (
      select s.*, am.worker_name,
        case
          when s.status = 'Pending' and s.plan_start::date < v_today then 'Overdue'
          when s.status = 'Pending' and s.plan_start::date >= v_today then 'Not Started'
          when s.status = 'Rework' then 'Rework'
          else s.status
        end as display_status,
        (
          (s.status = 'Pending' and s.plan_start::date < v_today) or
          (s.status = 'In Progress' and v_now > s.plan_end) or
          (s.status = 'Done' and coalesce(s.delay_hrs, 0) > 0)
        ) as is_delayed,
        rm.remark as reject_remark
      from epbl.schedule s
      left join assign_map am on am.job_no = s.job_no and am.seq = s.seq
      left join reject_map rm on rm.job_no = s.job_no and rm.seq = s.seq
      where not (s.process_name = 'INSPECTION' and s.status = 'Pending')
        and (p_job_no is null or s.job_no ilike '%' || p_job_no || '%')
    ),
    filtered as (
      select * from base
      where p_status is null or p_status = 'All'
        or (p_status = 'Delayed' and is_delayed)
        or (p_status = 'Not Started' and status = 'Pending' and plan_start::date >= v_today)
        or (p_status = 'In Progress' and status = 'In Progress')
        or (p_status = 'Completed' and status = 'Done')
        or (p_status = 'Pending Inspection' and status = 'Pending Inspection')
        or (p_status = 'Rework' and status = 'Rework')
    )
    select jsonb_build_object('success', true, 'count', count(*), 'results', coalesce(jsonb_agg(jsonb_build_object(
      'jobNo', job_no, 'productType', product_type, 'customer', customer, 'seq', seq,
      'processName', process_name, 'defaultWorker', default_worker, 'durHrs', dur_hrs,
      'planStart', to_char(plan_start, 'DD/MM/YYYY HH24:MI'), 'planEnd', to_char(plan_end, 'DD/MM/YYYY HH24:MI'),
      'actStart', case when act_start is not null then to_char(act_start, 'DD/MM/YYYY HH24:MI') else '' end,
      'actEnd', case when act_end is not null then to_char(act_end, 'DD/MM/YYYY HH24:MI') else '' end,
      'delayHrs', coalesce(delay_hrs, 0), 'status', status, 'displayStatus', display_status,
      'assignedWorker', coalesce(worker_name, ''), 'notes', coalesce(notes, ''),
      'rejectRemark', coalesce(reject_remark, '')
    )), '[]'::jsonb))
    from filtered
  );
end $$;

drop function if exists epbl.search_jobs(text, text);
grant execute on function epbl.search_jobs(text, text, text) to anon, authenticated;
