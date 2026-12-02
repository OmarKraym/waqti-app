-- Phase 30: payroll_sync_pull v2. The payroll app gets Waqti's own results: the company, each employee's first punch, for every
-- check-in the chargeable late minutes + the policy deduction and its state, and the overtime assignments with the actual time.
-- Run with: psql -v admin_email=<company admin email> -f <this file>   (supabase/local/test-db.sh runs it on a fresh copy)
\if :{?admin_email}
\else
  \echo 'usage: psql -v admin_email=<company admin email> -f <this file>'
  \quit
\endif
select set_config('waqti.admin_email', :'admin_email', false) \g /dev/null
create temp table t_res (n serial, name text, ok boolean, detail text);
grant all on t_res to public;
grant all on sequence t_res_n_seq to public;
create function pg_temp.ok(c boolean, name text, detail text default null) returns void language sql as
  $$ insert into t_res (name, ok, detail) values (name, coalesce(c, false), detail) $$;
create function pg_temp.err(q text) returns text language plpgsql as $$
begin execute q; return ''; exception when others then return sqlerrm; end $$;
create function pg_temp.at(d date, t text) returns timestamptz language sql as
  $$ select (d + t::time) at time zone 'Africa/Tripoli' $$;
create function pg_temp.sched9(p_emp uuid, p_comp uuid) returns void language plpgsql as $$
begin
  delete from public.employee_work_schedules where employee_id = p_emp;
  insert into public.employee_work_schedules (employee_id, weekday, is_workday, start_time, end_time, company_id)
  select p_emp, g, true, '09:00', '17:00', p_comp from generate_series(0, 6) g;
end $$;
create function pg_temp.clean(p_emp uuid) returns void language plpgsql as $$
begin
  delete from public.overtime_assignments where employee_id = p_emp;
  delete from public.attendance_sessions where employee_id = p_emp;
  delete from public.attendance_events where employee_id = p_emp;
  delete from public.requests where employee_id = p_emp;
end $$;
create function pg_temp.event(p_emp uuid, p_type text, p_at timestamptz) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.attendance_events (employee_id, event_type, occurred_at, within_geofence, authentication_method, location_status, needs_review, location_policy, metadata)
  values (p_emp, p_type::public.attendance_event_type, p_at, true, 'password', 'not_requested', false, 'none', '{}'::jsonb) returning id into v;
  return v;
end $$;
-- one closed session: check-in .. check-out
create function pg_temp.session(p_emp uuid, p_in timestamptz, p_out timestamptz) returns uuid language plpgsql as $$
declare i uuid; o uuid;
begin
  i := pg_temp.event(p_emp, 'check_in', p_in);
  o := pg_temp.event(p_emp, 'check_out', p_out);
  insert into public.attendance_sessions (employee_id, work_date, check_in_event_id, check_out_event_id, status)
  values (p_emp, (p_in at time zone 'Africa/Tripoli')::date, i, o, 'closed');
  return i;
end $$;
create function pg_temp.ev(r jsonb, p_id uuid) returns jsonb language sql as
  $$ select x from jsonb_array_elements(r -> 'events') x where x ->> 'event_id' = p_id::text $$;
create function pg_temp.emp(r jsonb, p_id uuid) returns jsonb language sql as
  $$ select x from jsonb_array_elements(r -> 'employees') x where x ->> 'id' = p_id::text $$;

do $tests$
declare
  v_admin uuid; a uuid; b uuid; v_comp uuid; v_tz text; today date; k text := 'zps_' || repeat('t', 40);
  r jsonb; s text; e1 uuid; e2 uuid; e3 uuid; e4 uuid; t_late uuid; oa uuid; oc uuid; d1 date; d2 date; d3 date;
  old_md5 text;
begin
  select u.id into v_admin from auth.users u where lower(u.email) = lower(current_setting('waqti.admin_email'));
  select company_id into v_comp from public.employees where id = v_admin;
  select timezone into v_tz from public.companies where id = v_comp;
  today := (now() at time zone v_tz)::date;
  select id into a from public.employees e where e.is_active and e.id <> v_admin and e.company_id = v_comp order by employee_number limit 1;
  select id into b from public.employees e where e.is_active and e.id not in (v_admin, a) and e.company_id = v_comp order by employee_number limit 1;
  update public.companies set punch_windows_enabled = false, late_grace_min = 0 where id = v_comp;
  update public.employees set late_grace_min = null, early_grace_min = null where id in (a, b);
  delete from public.company_holidays where company_id = v_comp;
  perform pg_temp.sched9(a, v_comp);
  perform pg_temp.sched9(b, v_comp);
  perform pg_temp.clean(a);
  perform pg_temp.clean(b);
  delete from public.deduction_policies where company_id = v_comp;
  insert into public.deduction_policies (company_id, effective_from, kind, params)
  values (v_comp, today - 60, 'proportional', '{"per_minutes":1,"deduct_minutes":2,"round_to":1,"rounding":"nearest"}');
  select id into t_late from public.permission_types where company_id = v_comp and mode = 'late_arrival' order by sort_order limit 1;
  update public.permission_types set max_per_month = null, max_minutes = null, days_back = 60, days_ahead = 0, is_active = true where id = t_late;

  -- ================================================================ 0. the key table and the key
  perform pg_temp.ok(to_regclass('private.payroll_sync_keys') is not null, 'the key table exists');
  insert into private.payroll_sync_keys (company_id, key_hash, label)
  values (v_comp, encode(extensions.digest(k, 'sha256'), 'hex'), 'test');

  -- three past working days
  d1 := today - 9; d2 := today - 8; d3 := today - 7;
  e1 := pg_temp.session(a, pg_temp.at(d1, '09:20'), pg_temp.at(d1, '17:00'));        -- late 20 -> policy x2 = 40, due
  e2 := pg_temp.session(a, pg_temp.at(d2, '09:10'), pg_temp.at(d2, '17:00'));        -- late 10, pending justification
  e3 := pg_temp.session(a, pg_temp.at(d3, '09:30'), pg_temp.at(d3, '20:00'));        -- late 30, approved justification; stays late
  e4 := pg_temp.session(b, pg_temp.at(today - 40, '09:00'), pg_temp.at(today - 40, '17:00'));  -- B: first punch long ago
  insert into public.requests (employee_id, request_type, status, start_at, end_at, company_id, permission_type_id, minutes)
  values (a, 'permission', 'pending', pg_temp.at(d2, '08:00'), pg_temp.at(d2, '09:15'), v_comp, t_late, 15),
         (a, 'permission', 'approved', pg_temp.at(d3, '08:00'), pg_temp.at(d3, '09:35'), v_comp, t_late, 35);
  insert into public.overtime_assignments (company_id, employee_id, assigned_by, start_at, end_at, minutes, status, assign_key)
  values (v_comp, a, v_admin, pg_temp.at(d3, '17:00'), pg_temp.at(d3, '19:00'), 120, 'assigned', gen_random_uuid())
  returning id into oa;
  insert into public.overtime_assignments (company_id, employee_id, assigned_by, start_at, end_at, minutes, status, assign_key, cancelled_at)
  values (v_comp, a, v_admin, pg_temp.at(d1, '17:00'), pg_temp.at(d1, '18:00'), 60, 'cancelled', gen_random_uuid(), now())
  returning id into oc;

  r := public.payroll_sync_pull(k, pg_temp.at(today - 10, '00:00'), pg_temp.at(today, '00:00'));

  -- ================================================================ 1. the old keys keep their shape
  perform pg_temp.ok(r ? 'employees' and r ? 'events' and r ? 'holidays' and r ? 'requests' and r ? 'schedules',
                     'the five old keys are still there');
  perform pg_temp.ok(pg_temp.ev(r, e1) ?& array['event_id', 'employee_id', 'event_type', 'occurred_at', 'needs_review'],
                     'an event keeps its old fields', pg_temp.ev(r, e1)::text);
  perform pg_temp.ok(pg_temp.emp(r, a) ?& array['id', 'employee_number', 'full_name', 'is_active', 'base_salary', 'components'],
                     'an employee keeps his old fields');

  -- ================================================================ 2. new keys
  perform pg_temp.ok(r ->> 'company_id' = v_comp::text, 'the company id', r ->> 'company_id');
  perform pg_temp.ok((pg_temp.emp(r, b) ->> 'first_punch_at')::timestamptz = pg_temp.at(today - 40, '09:00'),
                     'the first punch ever, even before the window', pg_temp.emp(r, b) ->> 'first_punch_at');
  perform pg_temp.ok((pg_temp.emp(r, a) ->> 'first_punch_at')::timestamptz = pg_temp.at(d1, '09:20'), 'A''s first punch');
  perform pg_temp.ok((select pg_temp.emp(r, e.id) ? 'first_punch_at' and pg_temp.emp(r, e.id) -> 'first_punch_at' = 'null'::jsonb
                      from public.employees e
                      where e.company_id = v_comp and e.deleted_at is null and e.id not in (a, b)
                        and not exists (select 1 from public.attendance_events x where x.employee_id = e.id) limit 1),
                     'an employee who never punched: first_punch_at is null');

  -- check-ins
  perform pg_temp.ok((pg_temp.ev(r, e1) ->> 'late_minutes')::int = 20 and (pg_temp.ev(r, e1) ->> 'deduction_minutes')::int = 40
                     and pg_temp.ev(r, e1) ->> 'deduction_state' = 'due',
                     'late 20, the policy deducts 40, due', pg_temp.ev(r, e1)::text);
  perform pg_temp.ok(pg_temp.ev(r, e2) ->> 'deduction_state' = 'pending' and (pg_temp.ev(r, e2) ->> 'deduction_minutes')::int = 20,
                     'a pending justification: provisional', pg_temp.ev(r, e2)::text);
  perform pg_temp.ok(pg_temp.ev(r, e3) ->> 'deduction_state' = 'excused' and (pg_temp.ev(r, e3) ->> 'deduction_minutes')::int = 0,
                     'an approved justification: excused, 0', pg_temp.ev(r, e3)::text);
  perform pg_temp.ok((select bool_and(x -> 'deduction_state' = 'null'::jsonb and x -> 'late_minutes' = 'null'::jsonb)
                      from jsonb_array_elements(r -> 'events') x where x ->> 'event_type' = 'check_out'),
                     'check-outs carry nulls');

  -- assignments
  perform pg_temp.ok(jsonb_array_length(r -> 'assignments') = 1, 'only the active assignment is sent', (r -> 'assignments')::text);
  perform pg_temp.ok((select x ->> 'id' = oa::text and (x ->> 'minutes')::int = 120 and (x ->> 'actual_minutes')::int = 120
                             and (x ->> 'start_at')::timestamptz = pg_temp.at(d3, '17:00')
                      from jsonb_array_elements(r -> 'assignments') x),
                     'the assignment with its actual time (worked until 20:00 -> the whole 120)', (r -> 'assignments')::text);
  update public.overtime_assignments set start_at = now() + interval '2 days', end_at = now() + interval '2 days 1 hour', minutes = 60 where id = oa;
  r := public.payroll_sync_pull(k, now() - interval '1 day', now() + interval '5 days');
  perform pg_temp.ok((select x -> 'actual_minutes' = 'null'::jsonb from jsonb_array_elements(r -> 'assignments') x where x ->> 'id' = oa::text),
                     'a future assignment: actual is null', (r -> 'assignments')::text);

  -- ================================================================ 3. the guards are unchanged
  s := pg_temp.err(format('select public.payroll_sync_pull(%L, now() - interval ''1 day'', now())', 'zps_' || repeat('x', 40)));
  perform pg_temp.ok(s = 'invalid_sync_key', 'a wrong key is refused', s);
  s := pg_temp.err(format('select public.payroll_sync_pull(%L, now() - interval ''200 days'', now())', k));
  perform pg_temp.ok(s = 'invalid_range', 'a too long range is refused', s);
  perform pg_temp.ok(has_function_privilege('anon', 'public.payroll_sync_pull(text, timestamptz, timestamptz)', 'execute'),
                     'anon may call it (the key is the guard)');
  perform pg_temp.ok(not has_table_privilege('anon', 'private.payroll_sync_keys', 'select'), 'anon cannot read the key table');

  perform pg_temp.clean(a);
  perform pg_temp.clean(b);
end
$tests$;

do $report$
declare v text;
begin
  select format('RESULT passed=%s failed=%s%s', count(*) filter (where ok), count(*) filter (where not ok),
           coalesce(E'\n' || string_agg(format('FAIL %s: %s [%s]', n, name, left(coalesce(detail, ''), 300)), E'\n') filter (where not ok), ''))
    into v from t_res;
  raise exception '%', v;
end
$report$;
