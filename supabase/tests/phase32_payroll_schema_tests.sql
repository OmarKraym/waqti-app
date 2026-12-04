-- Phase 32: the payroll schema. Closed to clients, every row tied to one company, changes audited, audit log append-only.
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
create function pg_temp.try_role(r text, u uuid, q text) returns text language plpgsql as $$
declare s text;
begin
  perform pg_temp.as_user(u);
  execute format('set local role %I', r);
  s := pg_temp.err(q);
  reset role;
  return s;
end $$;

do $tests$
declare
  v_owner uuid; a uuid; e2 uuid; v_comp uuid; v_comp2 uuid; le uuid; le2 uuid; br uuid; cat uuid; pv uuid; cy uuid;
  s text; t text; n int; rec record;
  v_tables text[] := array['legal_entities', 'branches', 'categories', 'employee_pay', 'employee_pay_components', 'rules',
                           'employee_rules', 'policy_versions', 'cycles', 'cycle_items', 'attendance_overrides', 'audit_log'];
begin
  select u.id into v_owner from auth.users u where lower(u.email) = lower(current_setting('waqti.admin_email'));
  select company_id into v_comp from public.employees where id = v_owner;
  select id into a from public.employees e where e.is_active and e.id <> v_owner and e.company_id = v_comp order by employee_number limit 1;
  perform pg_temp.as_user(v_owner);
  v_comp2 := public.platform_create_company('شركة اختبار المخطط', 'Africa/Tripoli');
  insert into auth.users (id, email, raw_app_meta_data, raw_user_meta_data)
  values (gen_random_uuid(), 'schema-iso@example.com', jsonb_build_object('company_id', v_comp2), '{"full_name":"موظف شركة أخرى"}')
  returning id into e2;

  -- ---------------------------------------------------------------- closed to clients
  perform pg_temp.ok(not has_schema_privilege('authenticated', 'payroll', 'usage') and not has_schema_privilege('anon', 'payroll', 'usage'),
    'no client role may use the payroll schema');
  foreach t in array v_tables loop
    perform pg_temp.ok((select c.relrowsecurity from pg_class c where c.oid = ('payroll.' || t)::regclass), 'RLS is on: ' || t);
    perform pg_temp.ok(not has_table_privilege('authenticated', 'payroll.' || t, 'select,insert,update,delete')
      and not has_table_privilege('anon', 'payroll.' || t, 'select,insert,update,delete'), 'no table grant to clients: ' || t);
  end loop;
  s := pg_temp.try_role('authenticated', v_owner, 'select count(*) from payroll.employee_pay');
  perform pg_temp.ok(s like 'permission denied%', 'even the owner cannot read payroll tables directly', s);
  s := pg_temp.try_role('anon', null, 'select count(*) from payroll.cycles');
  perform pg_temp.ok(s like 'permission denied%', 'anon cannot read payroll tables', s);
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'payroll' and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'));
  perform pg_temp.ok(n = 0, 'no payroll function is executable by clients', n::text);
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'payroll' and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) x where x ilike '%company_id%' or x ilike '%tenant_id%');
  perform pg_temp.ok(n = 0, 'no payroll function takes a company from its caller', n::text);

  -- ---------------------------------------------------------------- tenant consistency
  insert into payroll.legal_entities (tenant_id, name) values (v_comp, 'زعميط للتجارة') returning id into le;
  insert into payroll.legal_entities (tenant_id, name) values (v_comp2, 'شركة أخرى') returning id into le2;
  insert into payroll.branches (tenant_id, legal_entity_id, name) values (v_comp, le, 'الزاوية') returning id into br;
  insert into payroll.categories (tenant_id, name, policy) values (v_comp, 'ليبي', '{"bank_percent": 50}') returning id into cat;
  s := pg_temp.err(format('insert into payroll.branches (tenant_id, legal_entity_id, name) values (%L, %L, ''x'')', v_comp, le2));
  perform pg_temp.ok(s like '%violates foreign key%', 'a branch cannot hang under another company''s entity', s);
  s := pg_temp.err(format('insert into payroll.employee_pay (employee_id, tenant_id, legal_entity_id, center_code, emp_code, full_code) values (%L, %L, %L, ''110'', ''001'', ''110001'')', e2, v_comp, le));
  perform pg_temp.ok(s = 'tenant_mismatch', 'pay data cannot be filed under another company than the employee''s', s);
  s := pg_temp.err(format('insert into payroll.employee_pay (employee_id, tenant_id, legal_entity_id, center_code, emp_code, full_code) values (%L, %L, %L, ''110'', ''001'', ''110001'')', e2, v_comp2, le));
  perform pg_temp.ok(s like '%violates foreign key%', 'pay data cannot point at another company''s entity', s);
  perform pg_temp.as_user(v_owner);
  insert into payroll.employee_pay (employee_id, tenant_id, legal_entity_id, branch_id, category_id, center_code, emp_code, full_code, basic_salary)
  values (a, v_comp, le, br, cat, '110', '001', '110001', 900);
  perform pg_temp.ok(true, 'pay data of an own employee is accepted');
  s := pg_temp.err(format('insert into payroll.employee_pay (employee_id, tenant_id, legal_entity_id, center_code, emp_code, full_code, basic_salary) values (%L, %L, %L, ''1'', ''2'', ''12'', -1)', v_owner, v_comp, le));
  perform pg_temp.ok(s like '%check constraint%', 'a negative basic salary is refused', s);

  -- ---------------------------------------------------------------- audit
  select count(*) into n from payroll.audit_log l where l.tbl = 'employee_pay' and l.op = 'INSERT' and l.actor = v_owner and l.tenant_id = v_comp;
  perform pg_temp.ok(n = 1, 'an insert is audited with its actor and company', n::text);
  update payroll.employee_pay set basic_salary = 950 where employee_id = a;
  select * into rec from payroll.audit_log l where l.tbl = 'employee_pay' and l.op = 'UPDATE' order by l.id desc limit 1;
  perform pg_temp.ok((rec.before ->> 'basic_salary')::numeric = 900 and (rec.after ->> 'basic_salary')::numeric = 950,
    'an update keeps the old and the new value', coalesce(rec.before::text, 'null'));
  s := pg_temp.err('update payroll.audit_log set actor = null');
  perform pg_temp.ok(s = 'audit_log_append_only', 'the audit log cannot be changed', s);
  s := pg_temp.err('delete from payroll.audit_log');
  perform pg_temp.ok(s = 'audit_log_append_only', 'the audit log cannot be deleted from', s);
  s := pg_temp.err('truncate payroll.audit_log');
  perform pg_temp.ok(s = 'audit_log_append_only', 'the audit log cannot be truncated', s);

  -- ---------------------------------------------------------------- policy versions and cycles
  insert into payroll.policy_versions (tenant_id, version, effective_from, settings) values (v_comp, 1, '2026-10-26', '{"days_per_month": 30}') returning id into pv;
  s := pg_temp.err(format('insert into payroll.policy_versions (tenant_id, version, effective_from, settings) values (%L, 1, ''2026-11-26'', ''{}'')', v_comp));
  perform pg_temp.ok(s like '%duplicate key%', 'one version number per company', s);
  insert into payroll.policy_versions (tenant_id, version, effective_from, settings) values (v_comp2, 1, '2026-10-26', '{}');
  perform pg_temp.ok(true, '... but every company starts at version 1');
  insert into payroll.cycles (tenant_id, month, period_start, period_end, policy_version_id, policy_snapshot)
  values (v_comp, '2026-11', '2026-10-26', '2026-11-25', pv, '{"days_per_month": 30}') returning id into cy;
  s := pg_temp.err(format('insert into payroll.cycles (tenant_id, month, period_start, period_end) values (%L, ''2026-11'', ''2026-10-26'', ''2026-11-25'')', v_comp));
  perform pg_temp.ok(s like '%duplicate key%', 'one live cycle per month', s);
  s := pg_temp.err(format('insert into payroll.cycles (tenant_id, month, period_start, period_end, policy_version_id) values (%L, ''2026-12'', ''2026-11-26'', ''2026-12-31'', %L)', v_comp2, pv));
  perform pg_temp.ok(s like '%violates foreign key%', 'a cycle cannot use another company''s policy', s);
  s := pg_temp.err(format('insert into payroll.cycle_items (tenant_id, cycle_id, employee_id, data) values (%L, %L, %L, ''{}'')', v_comp2, cy, a));
  perform pg_temp.ok(s like '%violates foreign key%', 'a line cannot be filed into another company''s cycle', s);
  insert into payroll.cycle_items (tenant_id, cycle_id, employee_id, data, net) values (v_comp, cy, a, '{"basic_salary": 950}', 950);
  perform pg_temp.ok(true, 'a line of an own employee in an own cycle is accepted');
  s := pg_temp.err(format('insert into payroll.cycles (tenant_id, month, period_start, period_end) values (%L, ''2026-13'', ''2026-11-26'', ''2026-12-31'')', v_comp));
  perform pg_temp.ok(s like '%check constraint%', 'a month must be YYYY-MM', s);
  s := pg_temp.err(format('delete from public.employees where id = %L', a));
  perform pg_temp.ok(s <> '', 'an employee with pay data cannot be deleted', s);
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
