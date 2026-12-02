-- Phase 29: a forgotten check-in is caught in the first half hour (Omar, 2026-12-02, option B of the design
-- docs/superpowers/specs/2026-12-02-forgotten-checkin-alerts-design.md).
--   Line 1, no human work: at shift start + companies.missing_remind_min (default 20) an employee who has not checked in gets a push
--     «لم تسجّل حضورك بعد». Same conditions as the morning reminder (his «تذكير بتسجيل الحضور» switch, a push subscription, a working
--     day of his schedule, no official holiday, no company leave day, no approved leave, no check-in today, no open session); once a day.
--   Line 2, HR: private.missing_checkins (phase 23) lists a day from shift start + companies.missing_review_min (default 30), not from
--     the lateness grace any more, and only for employees who use the app (a movement ever, a bound phone, a fingerprint or a push
--     subscription). The grace_min column of admin_list_missing_checkins now carries that delay (the minutes after the shift start).
--   Forgotten check-outs: the server closes them every 10 minutes for every active company (private.close_forgotten_sessions of
--     phase 23), not only when the employee opens the app or the admin opens the review list.
--   Settings: admin_get_missing_alerts() (every admin level) / admin_set_missing_alerts(remind, review) (owner only;
--     5 <= remind <= review <= 180), audited.
--   Nothing about lateness, grace or deductions changes. The new work in push_tick runs in its own sub-transaction: if it fails, the
--   existing reminders and the sending of notifications still run.
-- Needs phase 23 (forgotten punches) and phase 26 (admin levels). Rollback: 20261202100000_phase29_forgotten_checkin_alerts_ROLLBACK.sql

do $guard$
begin
  if to_regprocedure('private.missing_checkins(uuid, uuid)') is null
     or to_regprocedure('private.close_forgotten_sessions(uuid)') is null
     or to_regclass('public.attendance_day_decisions') is null then
    raise exception 'phase29: the forgotten punches phase (23) must be applied first';
  end if;
  if to_regclass('private.admin_role_rpcs') is null then
    raise exception 'phase29: the admin levels phase (26) must be applied first';
  end if;
  if to_regprocedure('private.notify(uuid, uuid, text, text, text, text, text, integer)') is null
     or to_regprocedure('private.shift_bounds(uuid, date, text)') is null
     or to_regprocedure('private.approved_leave_on(uuid, date)') is null
     or to_regprocedure('private.holiday_on(uuid, date)') is null
     or to_regprocedure('private.leave_day_on(uuid, date)') is null then
    raise exception 'phase29: expected functions are missing';
  end if;
end
$guard$;

-- ---------------------------------------------------------------- the two delays (company settings)
alter table public.companies add column if not exists missing_remind_min smallint not null default 20;
alter table public.companies add column if not exists missing_review_min smallint not null default 30;
alter table public.companies drop constraint if exists companies_missing_alerts_check;
alter table public.companies add constraint companies_missing_alerts_check
  check (missing_remind_min between 5 and 180 and missing_review_min between 5 and 180 and missing_remind_min <= missing_review_min);

-- ---------------------------------------------------------------- the new reminder kind
alter table public.reminder_log drop constraint if exists reminder_log_kind_check;
alter table public.reminder_log add constraint reminder_log_kind_check check (kind in ('check_in', 'check_out', 'holiday', 'late_check_in'));
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('approval_needed', 'request_decided', 'reminder_check_in', 'reminder_check_out', 'test',
                  'overtime_assigned', 'overtime_cancelled', 'overtime_note', 'holiday', 'reminder_late'));

-- ---------------------------------------------------------------- who uses the app
create or replace function private.uses_app(p_employee uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.attendance_events x where x.employee_id = p_employee)
      or exists (select 1 from public.employee_devices d where d.employee_id = p_employee)
      or exists (select 1 from public.webauthn_credentials w where w.employee_id = p_employee)
      or exists (select 1 from public.push_subscriptions p where p.user_id = p_employee)
$$;
revoke all on function private.uses_app(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- line 2: the HR list (phase 23 function, two conditions changed)
create or replace function private.missing_checkins(p_company uuid, p_employee uuid default null)
returns table (employee_id uuid, employee_number text, full_name text, day date, shift_start timestamptz, grace_min integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tz text;
  v_today date;
begin
  select c.timezone into v_tz from public.companies c where c.id = p_company;
  if v_tz is null then
    return;
  end if;
  v_today := (now() at time zone v_tz)::date;
  return query
  select e.id, e.employee_number, e.full_name, d.day, sb.shift_start, c.missing_review_min::integer
  from public.employees e
  join public.companies c on c.id = e.company_id
  cross join lateral (select v_today - g as day from generate_series(0, 6) as g) d
  cross join lateral private.shift_bounds(e.id, d.day, v_tz) sb
  where e.company_id = p_company and (p_employee is null or e.id = p_employee)
    and e.is_active and e.deleted_at is null
    and sb.shift_end > sb.shift_start
    and d.day >= (e.created_at at time zone v_tz)::date
    and now() > sb.shift_start + make_interval(mins => c.missing_review_min::integer)
    and private.uses_app(e.id)
    and not exists (select 1 from public.attendance_events x
                    where x.employee_id = e.id and (x.occurred_at at time zone v_tz)::date = d.day)
    and private.approved_leave_on(e.id, d.day) is null
    and private.holiday_on(p_company, d.day) is null
    and not exists (select 1 from public.attendance_day_decisions q where q.employee_id = e.id and q.day = d.day);
end;
$$;
revoke all on function private.missing_checkins(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- line 1: the push to the employee
create or replace function private.enqueue_late_checkin_reminders(p_now timestamptz default now())
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_count integer := 0;
begin
  for r in
    select s.employee_id, s.company_id, c.timezone, (p_now at time zone c.timezone)::date as day, b.shift_start, c.missing_remind_min
    from public.notification_settings s
    join public.employees e on e.id = s.employee_id and e.is_active and e.deleted_at is null
    join public.companies c on c.id = s.company_id and c.is_active
    cross join lateral private.shift_bounds(s.employee_id, (p_now at time zone c.timezone)::date, c.timezone) b
    where s.remind_check_in
      and b.shift_end > b.shift_start
      and p_now >= b.shift_start + make_interval(mins => c.missing_remind_min::integer)
      and p_now < b.shift_start + make_interval(mins => c.missing_remind_min::integer) + interval '15 minutes'
      and exists (select 1 from public.push_subscriptions p where p.user_id = s.employee_id)
      and private.holiday_on(s.company_id, (p_now at time zone c.timezone)::date) is null
      and private.leave_day_on(s.company_id, (p_now at time zone c.timezone)::date) is null
      and private.approved_leave_on(s.employee_id, (p_now at time zone c.timezone)::date) is null
      and not exists (select 1 from public.attendance_events ev
                      where ev.employee_id = s.employee_id and ev.event_type = 'check_in'
                        and (ev.occurred_at at time zone c.timezone)::date = (p_now at time zone c.timezone)::date)
      and not exists (select 1 from public.attendance_sessions se where se.employee_id = s.employee_id and se.status = 'open')
  loop
    insert into public.reminder_log (employee_id, day, kind) values (r.employee_id, r.day, 'late_check_in') on conflict do nothing;
    if found then
      perform private.notify(r.employee_id, r.company_id, 'reminder_late', 'لم تسجّل حضورك بعد',
        'بدأ دوامك الساعة ' || to_char(r.shift_start at time zone r.timezone, 'HH24:MI') || '. إن كنت في العمل سجّل حضورك الآن.',
        './', 'reminder-late', 1800);
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end;
$$;
revoke all on function private.enqueue_late_checkin_reminders(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------- forgotten check-outs of every company
create or replace function private.close_all_forgotten_sessions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_company uuid;
  v_n integer := 0;
begin
  for v_company in select c.id from public.companies c where c.is_active loop
    v_n := v_n + private.close_forgotten_sessions(v_company);
  end loop;
  return v_n;
end;
$$;
revoke all on function private.close_all_forgotten_sessions() from public, anon, authenticated;

-- ---------------------------------------------------------------- the minute tick (pg_cron, phase 5b): two more steps, each isolated
create or replace function private.push_tick()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.enqueue_due_reminders(now());
  begin
    perform private.enqueue_late_checkin_reminders(now());
  exception when others then
    raise warning 'waqti push_tick: late check-in reminders failed: %', sqlerrm;
  end;
  if extract(minute from now())::integer % 10 = 0 then
    begin
      perform private.close_all_forgotten_sessions();
    exception when others then
      raise warning 'waqti push_tick: closing forgotten sessions failed: %', sqlerrm;
    end;
  end if;
  if exists (select 1 from public.notifications n
             where n.sent_at is null and n.attempts < 5
               and (n.claimed_at is null or n.claimed_at < now() - interval '2 minutes')
               and n.created_at > now() - make_interval(secs => n.ttl_seconds)) then
    perform private.push_kick();
  end if;
end;
$$;
revoke all on function private.push_tick() from public, anon, authenticated;

-- ---------------------------------------------------------------- the settings (admin panel «الدوام والبصمة»)
create or replace function public.admin_get_missing_alerts()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_company uuid := public.require_company_admin();
begin
  return (select jsonb_build_object('remind_min', c.missing_remind_min, 'review_min', c.missing_review_min)
          from public.companies c where c.id = v_company);
end;
$$;
revoke all on function public.admin_get_missing_alerts() from public, anon;
grant execute on function public.admin_get_missing_alerts() to authenticated;

create or replace function public.admin_set_missing_alerts(p_remind_min integer, p_review_min integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_company uuid := public.require_company_admin();
  v_old jsonb;
begin
  if p_remind_min is null or p_review_min is null
     or p_remind_min not between 5 and 180 or p_review_min not between 5 and 180 or p_remind_min > p_review_min then
    raise exception 'invalid_missing_alerts' using errcode = 'P0001';
  end if;
  select jsonb_build_object('remind_min', c.missing_remind_min, 'review_min', c.missing_review_min) into v_old
  from public.companies c where c.id = v_company for update;
  update public.companies set missing_remind_min = p_remind_min, missing_review_min = p_review_min where id = v_company;
  perform public.audit_write(v_company, 'company.missing_alerts', 'company', v_company::text,
    jsonb_build_object('from', v_old, 'to', jsonb_build_object('remind_min', p_remind_min, 'review_min', p_review_min)));
  return jsonb_build_object('remind_min', p_remind_min, 'review_min', p_review_min);
end;
$$;
revoke all on function public.admin_set_missing_alerts(integer, integer) from public, anon;
grant execute on function public.admin_set_missing_alerts(integer, integer) to authenticated;

-- Admin levels (phase 26): every level may read the delays (like the other punch settings); changing them stays with the owner,
-- like every company setting.
insert into private.admin_role_rpcs (role, rpc) values
  ('viewer', 'admin_get_missing_alerts'), ('supervisor', 'admin_get_missing_alerts'), ('hr_admin', 'admin_get_missing_alerts')
on conflict do nothing;
