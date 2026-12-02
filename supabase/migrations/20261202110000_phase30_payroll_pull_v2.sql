-- Phase 30: payroll_sync_pull v2 (read-only). The Zaameet payroll app gets Waqti's own results so both show the same numbers:
--   * company_id                         the company of the sync key (the payroll login checks an admin belongs to it)
--   * employees[].first_punch_at         the employee's first punch ever (payroll counts absence only from it; null = never)
--   * events[] check-in: late_minutes    private.punch_lateness (chargeable after the grace); deduction_minutes / deduction_state
--                                        from private.punch_deduction (none | due | pending | excused); null for check-outs
--   * assignments[]                      active overtime assignments touching the window, with Waqti's actual minutes
--                                        (private.overtime_actual; null for a window that has not started)
-- Same signature, same key check; only keys are added, so the payroll version already installed keeps working.
-- The key table is created here only if missing (it was made by the payroll app's waqti_setup.sql), so a fresh database can run it.
-- Rollback: 20261202110000_phase30_payroll_pull_v2_ROLLBACK.sql
do $guard$
begin
  if to_regprocedure('private.punch_deduction(uuid, uuid, timestamptz)') is null
     or to_regprocedure('private.punch_lateness(uuid, uuid, text, timestamptz)') is null
     or to_regprocedure('private.overtime_actual(uuid, timestamptz, timestamptz)') is null then
    raise exception 'phase30: needs phases 6, 19a and 19b';
  end if;
end
$guard$;

create table if not exists private.payroll_sync_keys (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  key_hash text not null unique,
  label text,
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  revoked_at timestamptz
);
revoke all on private.payroll_sync_keys from public, anon, authenticated;

create or replace function public.payroll_sync_pull(p_key text, p_from timestamptz, p_to timestamptz)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_company uuid;
  v_key uuid;
begin
  if p_key is null or length(p_key) < 32 or length(p_key) > 200 then
    raise exception 'invalid_sync_key' using errcode = '28000';
  end if;
  select k.company_id, k.id into v_company, v_key
  from private.payroll_sync_keys k
  where k.key_hash = encode(extensions.digest(p_key, 'sha256'), 'hex') and k.revoked_at is null;
  if v_company is null then
    raise exception 'invalid_sync_key' using errcode = '28000';
  end if;
  if p_from is null or p_to is null or p_to <= p_from or p_to - p_from > interval '125 days' then
    raise exception 'invalid_range' using errcode = '22023';
  end if;
  update private.payroll_sync_keys set last_used_at = now() where id = v_key;

  return jsonb_build_object(
    'company_id', v_company,
    'employees', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', e.id, 'employee_number', e.employee_number, 'full_name', e.full_name, 'is_active', e.is_active,
               'department', e.department, 'job_title', e.job_title, 'gender', e.gender,
               'birth_date', e.birth_date, 'hire_date', e.hire_date, 'work_location', wl.name,
               'base_salary', comp.base_salary,
               'first_punch_at', (select min(x.occurred_at) from public.attendance_events x where x.employee_id = e.id),
               'components', coalesce((select jsonb_agg(jsonb_build_object('name', sc.name, 'amount', sc.amount)
                                                        order by sc.sort_order, sc.id)
                                       from public.employee_salary_components sc
                                       where sc.employee_id = e.id and sc.company_id = v_company), '[]'::jsonb)))
      from public.employees e
      left join public.work_locations wl on wl.id = e.work_location_id
      left join public.employee_compensation comp on comp.employee_id = e.id and comp.company_id = v_company
      where e.company_id = v_company and e.deleted_at is null), '[]'::jsonb),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('event_id', ev.id, 'employee_id', ev.employee_id, 'event_type', ev.event_type,
                                          'occurred_at', ev.occurred_at, 'needs_review', coalesce(ev.needs_review, false),
                                          'late_minutes', case when ev.event_type = 'check_in'
                                                               then private.punch_lateness(ev.employee_id, ev.id, 'check_in', ev.occurred_at) end,
                                          'deduction_minutes', (d.v ->> 'minutes')::integer,
                                          'deduction_state', d.v ->> 'state')
                       order by ev.occurred_at)
      from public.attendance_events ev
      left join lateral (select case when ev.event_type = 'check_in'
                                     then private.punch_deduction(ev.employee_id, ev.id, ev.occurred_at) end as v) d on true
      where ev.company_id = v_company and ev.occurred_at >= p_from and ev.occurred_at < p_to), '[]'::jsonb),
    'holidays', coalesce((
      select jsonb_agg(jsonb_build_object('id', h.id, 'name', h.name, 'start_date', h.start_date, 'end_date', h.end_date,
                                          'repeats_yearly', h.repeats_yearly))
      from public.company_holidays h
      where h.company_id = v_company and h.cancelled_at is null
        and (h.repeats_yearly or (h.start_date <= p_to::date and h.end_date >= p_from::date))), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'employee_id', r.employee_id, 'type', r.request_type,
                                          'leave_type', r.leave_type, 'start_at', r.start_at, 'end_at', r.end_at,
                                          'kind_name', k.name))
      from public.requests r
      left join public.custom_request_kinds k on k.id = r.custom_kind_id
      where r.company_id = v_company and r.status = 'approved' and r.request_type in ('leave', 'permission')
        and r.start_at < p_to and r.end_at >= p_from), '[]'::jsonb),
    'schedules', coalesce((
      select jsonb_agg(jsonb_build_object('employee_id', w.employee_id, 'weekday', w.weekday, 'is_workday', w.is_workday,
                                          'start_time', to_char(w.start_time, 'HH24:MI'), 'end_time', to_char(w.end_time, 'HH24:MI')))
      from public.employee_work_schedules w where w.company_id = v_company), '[]'::jsonb),
    'assignments', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'employee_id', o.employee_id, 'start_at', o.start_at, 'end_at', o.end_at,
                                          'minutes', o.minutes,
                                          'actual_minutes', case when o.start_at < now()
                                                                 then private.overtime_actual(o.employee_id, o.start_at, o.end_at) end)
                       order by o.start_at)
      from public.overtime_assignments o
      where o.company_id = v_company and o.status = 'assigned' and o.start_at < p_to and o.end_at > p_from), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.payroll_sync_pull(text, timestamptz, timestamptz) from public;
grant execute on function public.payroll_sync_pull(text, timestamptz, timestamptz) to anon, authenticated;
