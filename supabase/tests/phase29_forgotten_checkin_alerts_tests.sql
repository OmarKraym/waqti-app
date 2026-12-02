-- Phase 29: a forgotten check-in. Line 1: a push to the employee at shift start + missing_remind_min. Line 2: the HR list from shift
-- start + missing_review_min, only for people who use the app. The server closes forgotten check-outs of every company. Settings.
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
create function pg_temp.as_user(u uuid) returns void language sql as
  $$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true) $$;
create function pg_temp.err(q text) returns text language plpgsql as $$
begin execute q; return ''; exception when others then return sqlerrm; end $$;
create function pg_temp.try_as(u uuid, q text) returns text language plpgsql as $$
declare s text;
begin
  perform pg_temp.as_user(u);
  set local role authenticated;
  s := pg_temp.err(q);
  reset role;
  return s;
end $$;
create function pg_temp.sched9(p_emp uuid, p_comp uuid) returns void language plpgsql as $$
begin
  delete from public.employee_work_schedules where employee_id = p_emp;
  insert into public.employee_work_schedules (employee_id, weekday, is_workday, start_time, end_time, company_id)
  select p_emp, g, true, '09:00', '17:00', p_comp from generate_series(0, 6) g;
end $$;
create function pg_temp.clean(p_emp uuid) returns void language plpgsql as $$
begin
  delete from public.attendance_sessions where employee_id = p_emp;
  delete from public.attendance_events where employee_id = p_emp;
  delete from public.requests where employee_id = p_emp;
  delete from public.notifications where user_id = p_emp;
  delete from public.reminder_log where employee_id = p_emp;
  delete from public.employee_devices where employee_id = p_emp;
  delete from public.webauthn_credentials where employee_id = p_emp;
  delete from public.push_subscriptions where user_id = p_emp;
  delete from public.attendance_day_decisions where employee_id = p_emp;
end $$;
create function pg_temp.sub(p_emp uuid, p_comp uuid) returns void language sql as $$
  insert into public.push_subscriptions (user_id, company_id, endpoint, p256dh, auth)
  values (p_emp, p_comp, 'https://push.example/' || p_emp, repeat('p', 87), repeat('a', 22)) $$;
create function pg_temp.event(p_emp uuid, p_type text, p_at timestamptz) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.attendance_events (employee_id, event_type, occurred_at, within_geofence, authentication_method, location_status, needs_review, location_policy, metadata)
  values (p_emp, p_type::public.attendance_event_type, p_at, true, 'password', 'not_requested', false, 'none', '{}'::jsonb) returning id into v;
  return v;
end $$;
-- the days the HR list shows for an employee, oldest first
create function pg_temp.md(p_emp uuid) returns text language sql as $$
  select coalesce(string_agg(m.day::text, ',' order by m.day), '')
  from private.missing_checkins((select e.company_id from public.employees e where e.id = p_emp), p_emp) m $$;
-- late reminders sent to one employee
create function pg_temp.late(p_emp uuid) returns integer language sql as $$
  select count(*)::integer from public.notifications n where n.user_id = p_emp and n.kind = 'reminder_late' $$;

do $tests$
declare
  v_admin uuid; a uuid; b uuid; v_comp uuid; v_tz text; today date; t9 timestamptz; s text; r jsonb; n int; ev uuid;
begin
  select u.id into v_admin from auth.users u where lower(u.email) = lower(current_setting('waqti.admin_email'));
  select company_id into v_comp from public.employees where id = v_admin;
  select timezone into v_tz from public.companies where id = v_comp;
  select id into a from public.employees e where e.is_active and e.id <> v_admin and e.company_id = v_comp order by employee_number limit 1;
  select id into b from public.employees e where e.is_active and e.id not in (v_admin, a) and e.company_id = v_comp order by employee_number limit 1;
  update public.employees set location_policy = 'none', late_grace_min = null, created_at = now() - interval '60 days', deleted_at = null, is_active = true where id in (a, b);
  update public.companies set punch_windows_enabled = false, late_grace_min = 0 where id = v_comp;
  delete from public.company_holidays where company_id = v_comp;
  perform pg_temp.sched9(a, v_comp);
  perform pg_temp.sched9(b, v_comp);
  perform pg_temp.clean(a);
  perform pg_temp.clean(b);
  today := (now() at time zone v_tz)::date;          -- the test clock: 10:00 local
  t9 := (today + time '09:00') at time zone v_tz;     -- today's shift start

  -- ================================================================ 1. the two delays
  perform pg_temp.ok((select missing_remind_min = 20 and missing_review_min = 30 from public.companies where id = v_comp),
                     'defaults: remind after 20 minutes, show HR after 30');
  s := pg_temp.err(format('update public.companies set missing_remind_min = 40, missing_review_min = 30 where id = %L', v_comp));
  perform pg_temp.ok(s like '%companies_missing_alerts_check%', 'the reminder cannot come after the HR list', s);
  s := pg_temp.err(format('update public.companies set missing_remind_min = 4 where id = %L', v_comp));
  perform pg_temp.ok(s like '%companies_missing_alerts_check%', 'less than 5 minutes is refused', s);
  s := pg_temp.err(format('update public.companies set missing_review_min = 181 where id = %L', v_comp));
  perform pg_temp.ok(s like '%companies_missing_alerts_check%', 'more than 180 minutes is refused', s);

  -- ================================================================ 2. settings functions
  perform pg_temp.as_user(v_admin);
  set local role authenticated;
  r := public.admin_get_missing_alerts();
  reset role;
  perform pg_temp.ok(r = '{"remind_min": 20, "review_min": 30}'::jsonb, 'the owner reads the delays', r::text);
  delete from public.audit_log where action = 'company.missing_alerts';
  perform pg_temp.as_user(v_admin);
  set local role authenticated;
  r := public.admin_set_missing_alerts(15, 45);
  reset role;
  perform pg_temp.ok(r = '{"remind_min": 15, "review_min": 45}'::jsonb
                     and (select missing_remind_min = 15 and missing_review_min = 45 from public.companies where id = v_comp),
                     'the owner saves them', r::text);
  perform pg_temp.ok((select count(*) from public.audit_log where company_id = v_comp and action = 'company.missing_alerts'
                       and details -> 'from' ->> 'review_min' = '30' and details -> 'to' ->> 'review_min' = '45') = 1,
                     'the change is audited (from and to)');
  s := pg_temp.try_as(v_admin, 'select public.admin_set_missing_alerts(50, 40)');
  perform pg_temp.ok(s = 'invalid_missing_alerts', 'reminder after the HR list is refused', s);
  s := pg_temp.try_as(v_admin, 'select public.admin_set_missing_alerts(null, 40)');
  perform pg_temp.ok(s = 'invalid_missing_alerts', 'an empty value is refused', s);
  s := pg_temp.try_as(a, 'select public.admin_get_missing_alerts()');
  perform pg_temp.ok(s = 'forbidden', 'an employee cannot read them', s);
  s := pg_temp.try_as(a, 'select public.admin_set_missing_alerts(10, 20)');
  perform pg_temp.ok(s = 'forbidden', 'an employee cannot change them', s);
  update public.company_members set role = 'hr_admin' where user_id = b;
  s := pg_temp.try_as(b, 'select public.admin_get_missing_alerts()');
  perform pg_temp.ok(s = '', 'an HR admin may read them', s);
  s := pg_temp.try_as(b, 'select public.admin_set_missing_alerts(10, 20)');
  perform pg_temp.ok(s = 'forbidden', 'only the owner changes them (a company setting)', s);
  update public.company_members set role = 'viewer' where user_id = b;
  s := pg_temp.try_as(b, 'select public.admin_get_missing_alerts()');
  perform pg_temp.ok(s = '', 'a viewer may read them', s);
  update public.company_members set role = 'employee' where user_id = b;
  update public.companies set missing_remind_min = 20, missing_review_min = 30 where id = v_comp;

  -- ================================================================ 3. the HR list (line 2)
  perform pg_temp.ok(pg_temp.md(a) = '', 'someone who never used the app is not listed (no movement, phone, fingerprint or push)', pg_temp.md(a));
  insert into public.employee_devices (employee_id, company_id, key_hash) values (a, v_comp, 'k-a');
  perform pg_temp.ok(pg_temp.md(a) like '%' || today::text, 'a bound phone counts: today is listed (shift 09:00, now 10:00, delay 30)', pg_temp.md(a));
  perform pg_temp.ok(array_length(string_to_array(pg_temp.md(a), ','), 1) = 7, 'the last 7 days, as in phase 23', pg_temp.md(a));
  -- the boundary, measured from the test clock (it starts at 10:00 and keeps running)
  n := floor(extract(epoch from now() - t9) / 60)::int;
  update public.companies set missing_remind_min = 5, missing_review_min = least(n + 2, 180) where id = v_comp;
  perform pg_temp.ok(pg_temp.md(a) not like '%' || today::text, 'delay a little longer than the time since shift start: today is not listed yet', n::text || ' / ' || pg_temp.md(a));
  update public.companies set missing_review_min = greatest(n - 2, 5) where id = v_comp;
  perform pg_temp.ok(pg_temp.md(a) like '%' || today::text, 'delay a little shorter: today is listed', n::text || ' / ' || pg_temp.md(a));
  update public.companies set missing_remind_min = 20 where id = v_comp;
  update public.companies set missing_review_min = 30 where id = v_comp;
  update public.employees set late_grace_min = 120 where id = a;
  perform pg_temp.ok(pg_temp.md(a) like '%' || today::text, 'the lateness grace (120) no longer delays the list', pg_temp.md(a));
  update public.employees set late_grace_min = null where id = a;
  perform pg_temp.as_user(v_admin);
  set local role authenticated;
  select count(*) into n from public.admin_list_missing_checkins() m where m.employee_id = a and m.day = today and m.grace_min = 30;
  reset role;
  perform pg_temp.ok(n = 1, 'admin_list_missing_checkins gives the delay in grace_min', n::text);
  -- the other ways of "uses the app"
  perform pg_temp.ok(pg_temp.md(b) = '', 'b does not use the app: not listed');
  perform pg_temp.sub(b, v_comp);
  perform pg_temp.ok(pg_temp.md(b) <> '', 'a push subscription counts', pg_temp.md(b));
  delete from public.push_subscriptions where user_id = b;
  ev := pg_temp.event(b, 'check_in', now() - interval '20 days');
  perform pg_temp.ok(pg_temp.md(b) like '%' || today::text, 'one movement ever (20 days ago) counts', pg_temp.md(b));
  perform pg_temp.clean(b);
  -- a movement today takes today out
  ev := pg_temp.event(a, 'check_in', t9 + interval '40 minutes');
  perform pg_temp.ok(pg_temp.md(a) not like '%' || today::text, 'he checked in today: today leaves the list', pg_temp.md(a));
  perform pg_temp.clean(a);

  -- ================================================================ 4. the push (line 1)
  insert into public.notification_settings (employee_id, company_id, remind_check_in, check_in_before, remind_check_out, check_out_before)
  values (a, v_comp, true, 5, true, 0)
  on conflict (employee_id) do update set remind_check_in = true;
  perform pg_temp.sub(a, v_comp);
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '19 minutes') = 0 and pg_temp.late(a) = 0, 'not before shift start + 20');
  n := private.enqueue_late_checkin_reminders(t9 + interval '20 minutes');
  perform pg_temp.ok(n = 1 and pg_temp.late(a) = 1, 'at shift start + 20 he gets it', n::text);
  perform pg_temp.ok((select n.title = 'لم تسجّل حضورك بعد' and n.body = 'بدأ دوامك الساعة 09:00. إن كنت في العمل سجّل حضورك الآن.'
                             and n.tag = 'reminder-late' and n.ttl_seconds = 1800
                      from public.notifications n where n.user_id = a and n.kind = 'reminder_late'),
                     'its title, text, tag and life', (select n.body from public.notifications n where n.user_id = a and n.kind = 'reminder_late'));
  perform private.enqueue_late_checkin_reminders(t9 + interval '25 minutes');
  perform pg_temp.ok(pg_temp.late(a) = 1, 'once a day only');
  delete from public.notifications where user_id = a;
  delete from public.reminder_log where employee_id = a;
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '35 minutes') = 0, 'not after the 15 minutes window (a late tick never nags)');
  update public.companies set missing_remind_min = 10 where id = v_comp;
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '12 minutes') = 1, 'the company delay decides (10 minutes)');
  update public.companies set missing_remind_min = 20 where id = v_comp;
  -- each reason for silence
  delete from public.notifications where user_id = a;
  delete from public.reminder_log where employee_id = a;
  ev := pg_temp.event(a, 'check_in', t9 + interval '2 minutes');
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 0, 'he already checked in: nothing');
  delete from public.attendance_events where employee_id = a;
  update public.notification_settings set remind_check_in = false where employee_id = a;
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 0, 'his check-in reminder switch is off: nothing');
  update public.notification_settings set remind_check_in = true where employee_id = a;
  delete from public.push_subscriptions where user_id = a;
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 0, 'no push subscription: nothing');
  perform pg_temp.sub(a, v_comp);
  insert into public.company_holidays (company_id, name, start_date, end_date) values (v_comp, 'عطلة اختبار', today, today);
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 0, 'official holiday: nothing');
  delete from public.company_holidays where company_id = v_comp;
  update public.employee_work_schedules set is_workday = false where employee_id = a and weekday = extract(dow from today)::int;
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 0, 'his weekly day off: nothing');
  perform pg_temp.sched9(a, v_comp);
  insert into public.requests (employee_id, company_id, request_type, leave_type, status, start_at, end_at, days, decided_at)
  values (a, v_comp, 'leave', 'annual', 'approved', today::timestamp at time zone v_tz, (today + 1)::timestamp at time zone v_tz, 1, now());
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 0, 'approved leave today: nothing');
  delete from public.requests where employee_id = a;
  update public.employees set is_active = false where id = a;
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 0, 'inactive employee: nothing');
  update public.employees set is_active = true where id = a;
  perform pg_temp.ok(private.enqueue_late_checkin_reminders(t9 + interval '20 minutes') = 1, 'and back to normal: he gets it');

  -- ================================================================ 5. forgotten check-outs of every company, from the tick
  perform pg_temp.clean(a);
  update public.companies set punch_windows_enabled = false where id = v_comp;
  ev := pg_temp.event(a, 'check_in', now() - interval '30 hours');
  insert into public.attendance_sessions (employee_id, work_date, check_in_event_id, status)
  values (a, ((now() - interval '30 hours') at time zone v_tz)::date, ev, 'open');
  n := private.close_all_forgotten_sessions();
  perform pg_temp.ok(n >= 1 and (select status::text from public.attendance_sessions where check_in_event_id = ev) = 'missed_checkout'
                     and (select needs_review from public.attendance_events where id = ev),
                     'the server closes a forgotten check-out and sends it to review, with nobody opening anything', n::text);
  s := pg_get_functiondef('private.push_tick()'::regprocedure);
  perform pg_temp.ok(s like '%enqueue_due_reminders(now())%' and s like '%enqueue_late_checkin_reminders(now())%'
                     and s like '%close_all_forgotten_sessions()%' and s like '%% 10 = 0%'
                     and (length(s) - length(replace(s, 'exception when others', ''))) / length('exception when others') = 2
                     and s like '%push_kick()%',
                     'the minute tick: old reminders, the new reminder and the closing (every 10 minutes) each isolated, then sending');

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
