-- Rollback of phase 29 (forgotten check-in alerts). Puts back phase 23's list (delay = lateness grace, every employee), the
-- phase 5b minute tick, and removes the delays, the new reminder kind (its log rows and its notifications) and the settings functions.
-- Sessions the server already closed as "missed check-out" stay closed: that is data, not structure.

delete from private.admin_role_rpcs where rpc in ('admin_get_missing_alerts', 'admin_set_missing_alerts');
drop function if exists public.admin_set_missing_alerts(integer, integer);
drop function if exists public.admin_get_missing_alerts();

create or replace function private.push_tick()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.enqueue_due_reminders(now());
  if exists (select 1 from public.notifications n
             where n.sent_at is null and n.attempts < 5
               and (n.claimed_at is null or n.claimed_at < now() - interval '2 minutes')
               and n.created_at > now() - make_interval(secs => n.ttl_seconds)) then
    perform private.push_kick();
  end if;
end;
$$;

revoke all on function private.push_tick() from public, anon, authenticated;

drop function if exists private.close_all_forgotten_sessions();
drop function if exists private.enqueue_late_checkin_reminders(timestamptz);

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
  select e.id, e.employee_number, e.full_name, d.day, sb.shift_start, coalesce(e.late_grace_min, c.late_grace_min)::integer
  from public.employees e
  join public.companies c on c.id = e.company_id
  cross join lateral (select v_today - g as day from generate_series(0, 6) as g) d
  cross join lateral private.shift_bounds(e.id, d.day, v_tz) sb
  where e.company_id = p_company and (p_employee is null or e.id = p_employee)
    and e.is_active and e.deleted_at is null
    and sb.shift_end > sb.shift_start
    and d.day >= (e.created_at at time zone v_tz)::date
    and now() > sb.shift_start + make_interval(mins => coalesce(e.late_grace_min, c.late_grace_min)::integer)
    and not exists (select 1 from public.attendance_events x
                    where x.employee_id = e.id and (x.occurred_at at time zone v_tz)::date = d.day)
    and private.approved_leave_on(e.id, d.day) is null
    and private.holiday_on(p_company, d.day) is null
    and not exists (select 1 from public.attendance_day_decisions q where q.employee_id = e.id and q.day = d.day);
end;
$$;
revoke all on function private.missing_checkins(uuid, uuid) from public, anon, authenticated;

drop function if exists private.uses_app(uuid);

delete from public.notifications where kind = 'reminder_late';
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('approval_needed', 'request_decided', 'reminder_check_in', 'reminder_check_out', 'test',
                  'overtime_assigned', 'overtime_cancelled', 'overtime_note', 'holiday'));
delete from public.reminder_log where kind = 'late_check_in';
alter table public.reminder_log drop constraint if exists reminder_log_kind_check;
alter table public.reminder_log add constraint reminder_log_kind_check check (kind in ('check_in', 'check_out', 'holiday'));

alter table public.companies drop constraint if exists companies_missing_alerts_check;
alter table public.companies drop column if exists missing_review_min;
alter table public.companies drop column if exists missing_remind_min;
