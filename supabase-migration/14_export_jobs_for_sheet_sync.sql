-- One-way, read-only export used by a Google Apps Script time trigger to mirror
-- epbl.jobs into the "Jobs" tab of the legacy Google Sheet (frozen since the
-- 2026-09-22 Supabase cutover, no longer written to by the app itself).
--
-- REDACTED 2026-12-08: this file originally hardcoded the shared secret
-- here in plaintext, committed to this public repo and granted to anon —
-- the 2026-12-05 daily audit flagged it Critical since anyone reading
-- GitHub could read the key and dump epbl.jobs. The secret was rotated the
-- same day to a bcrypt hash lookup in 15_rotate_export_jobs_secret.sql
-- (which supersedes the function body below via CREATE OR REPLACE) — the
-- literal value that was here is permanently dead and has been removed
-- from this file. See 15_rotate_export_jobs_secret.sql for the live logic.
create or replace function epbl.export_jobs_for_sheet(p_key text)
returns jsonb
language plpgsql
security definer
set search_path = epbl, public
as $$
begin
  if p_key is distinct from '<REDACTED-ROTATED-SEE-FILE-15>' then
    return jsonb_build_object('success', false, 'error', 'Not authorized');
  end if;
  return jsonb_build_object(
    'success', true,
    'jobs', coalesce((select jsonb_agg(to_jsonb(j)) from epbl.jobs j), '[]'::jsonb)
  );
end;
$$;

grant execute on function epbl.export_jobs_for_sheet(text) to anon;
