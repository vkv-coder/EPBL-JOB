-- The shared secret gating epbl.export_jobs_for_sheet() (added in
-- 14_export_jobs_for_sheet_sync.sql) was committed to this public repo in
-- plaintext and is therefore burned. This migration removes the
-- literal-string check entirely and replaces it with a bcrypt hash lookup
-- in a new epbl.sync_secrets table.
--
-- The actual secret value is NEVER written to this file or any other
-- committed source — it is set once via a SQL Editor statement run by hand
-- (see the operator's own notes) and shared with the Apps Script SheetSync
-- trigger out-of-band.

create table if not exists epbl.sync_secrets (
  name text primary key,
  secret_hash text not null,
  rotated_at timestamptz not null default now()
);

create or replace function epbl.export_jobs_for_sheet(p_key text)
returns jsonb
language plpgsql
security definer
set search_path = epbl, extensions
as $$
declare v_hash text;
begin
  select secret_hash into v_hash from epbl.sync_secrets where name = 'sheet_sync';
  if v_hash is null or v_hash <> crypt(p_key, v_hash) then
    return jsonb_build_object('success', false, 'error', 'Not authorized');
  end if;
  return jsonb_build_object(
    'success', true,
    'jobs', coalesce((select jsonb_agg(to_jsonb(j)) from epbl.jobs j), '[]'::jsonb)
  );
end;
$$;

grant execute on function epbl.export_jobs_for_sheet(text) to anon;
