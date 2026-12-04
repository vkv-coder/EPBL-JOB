-- One-way, read-only export used by a Google Apps Script time trigger to mirror
-- epbl.jobs into the "Jobs" tab of the legacy Google Sheet (frozen since the
-- 2026-09-22 Supabase cutover, no longer written to by the app itself).
-- Gated by a shared secret rather than an admin session token, since this is
-- a backend-to-backend sync call, not an interactive user action.
create or replace function epbl.export_jobs_for_sheet(p_key text)
returns jsonb
language plpgsql
security definer
set search_path = epbl, public
as $$
begin
  if p_key is distinct from '9f13e7ea3ee669095f1efb8591a894c7a2d77e75613b59ab' then
    return jsonb_build_object('success', false, 'error', 'Not authorized');
  end if;
  return jsonb_build_object(
    'success', true,
    'jobs', coalesce((select jsonb_agg(to_jsonb(j)) from epbl.jobs j), '[]'::jsonb)
  );
end;
$$;

grant execute on function epbl.export_jobs_for_sheet(text) to anon;
