-- Rollback of phase 30: payroll_sync_pull back to the body that ran in production before phase 30
-- (md5(prosrc) b468db9cac0680ebfcc94dff786d4cc1). The key table is left as it is (it existed before).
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
    'employees', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', e.id, 'employee_number', e.employee_number, 'full_name', e.full_name, 'is_active', e.is_active,
               'department', e.department, 'job_title', e.job_title, 'gender', e.gender,
               'birth_date', e.birth_date, 'hire_date', e.hire_date, 'work_location', wl.name,
               'base_salary', comp.base_salary,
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
                                          'occurred_at', ev.occurred_at, 'needs_review', coalesce(ev.needs_review, false))
                       order by ev.occurred_at)
      from public.attendance_events ev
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
      from public.employee_work_schedules w where w.company_id = v_company), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.payroll_sync_pull(text, timestamptz, timestamptz) from public;
grant execute on function public.payroll_sync_pull(text, timestamptz, timestamptz) to anon, authenticated;
