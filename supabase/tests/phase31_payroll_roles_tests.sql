-- Phase 31: payroll roles. Payroll has its own two roles (payroll_admin, payroll_approver), kept in Waqti because Waqti owns identity.
-- The company owner holds both. HR admins, supervisors and viewers hold none unless the owner grants one.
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
create function pg_temp.as_user(u uuid, app jsonb default '{}') returns void language sql as
  $$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated', 'app_metadata', app)::text, true) $$;
create function pg_temp.err(q text) returns text language plpgsql as $$
begin execute q; return ''; exception when others then return sqlerrm; end $$;
create function pg_temp.try_as(u uuid, q text, app jsonb default '{}') returns text language plpgsql as $$
declare s text;
begin
  perform pg_temp.as_user(u, app);
  set local role authenticated;
  s := pg_temp.err(q);
  reset role;
  return s;
end $$;
create function pg_temp.run_as(u uuid, q text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.as_user(u);
  set local role authenticated;
  execute q into r;
  reset role;
  return r;
end $$;

do $tests$
declare
  v_owner uuid; a uuid; b uuid; h uuid; e2 uuid; v_comp uuid; v_comp2 uuid; r jsonb; s text;
begin
  select u.id into v_owner from auth.users u where lower(u.email) = lower(current_setting('waqti.admin_email'));
  select company_id into v_comp from public.employees where id = v_owner;
  select id into a from public.employees e where e.is_active and e.id <> v_owner and e.company_id = v_comp order by employee_number offset 0 limit 1;
  select id into b from public.employees e where e.is_active and e.id <> v_owner and e.company_id = v_comp order by employee_number offset 1 limit 1;
  select id into h from public.employees e where e.is_active and e.id <> v_owner and e.company_id = v_comp order by employee_number offset 2 limit 1;
  update public.company_members set role = 'hr_admin' where user_id = h;

  -- ---------------------------------------------------------------- grants on the functions
  perform pg_temp.ok(has_function_privilege('authenticated', 'public.payroll_context()', 'execute'), 'payroll_context is open to signed-in users');
  perform pg_temp.ok(not has_function_privilege('anon', 'public.payroll_context()', 'execute'), 'payroll_context is closed to anon');
  perform pg_temp.ok(not has_function_privilege('authenticated', 'public.require_payroll_role(text)', 'execute'),
    'require_payroll_role is not callable by clients');
  perform pg_temp.ok(has_function_privilege('authenticated', 'public.admin_set_payroll_roles(uuid, text[])', 'execute')
    and not has_function_privilege('anon', 'public.admin_set_payroll_roles(uuid, text[])', 'execute'), 'admin_set_payroll_roles: authenticated only');
  perform pg_temp.ok(not has_table_privilege('authenticated', 'private.payroll_members', 'select'), 'payroll_members is not readable by clients');

  -- ---------------------------------------------------------------- context
  r := pg_temp.run_as(v_owner, 'select public.payroll_context()');
  perform pg_temp.ok((r ->> 'is_owner')::boolean and r -> 'roles' = '["payroll_admin","payroll_approver"]'::jsonb
    and (r ->> 'company_id')::uuid = v_comp, 'the owner holds both payroll roles', r::text);
  r := pg_temp.run_as(a, 'select public.payroll_context()');
  perform pg_temp.ok(r -> 'roles' = '[]'::jsonb and not (r ->> 'is_owner')::boolean, 'a plain employee holds no payroll role', r::text);
  r := pg_temp.run_as(h, 'select public.payroll_context()');
  perform pg_temp.ok(r -> 'roles' = '[]'::jsonb, 'an hr_admin holds no payroll role by default', r::text);

  -- ---------------------------------------------------------------- the owner grants
  s := pg_temp.try_as(v_owner, format('select public.admin_set_payroll_roles(%L, %L)', a, '{payroll_admin}'));
  perform pg_temp.ok(s = '', 'the owner grants payroll_admin', s);
  r := pg_temp.run_as(a, 'select public.payroll_context()');
  perform pg_temp.ok(r -> 'roles' = '["payroll_admin"]'::jsonb, '... and the employee now holds exactly that role', r::text);
  perform pg_temp.ok(exists (select 1 from public.audit_log l where l.action = 'payroll_roles_set' and l.target_id = a::text),
    'the grant is audited');
  s := pg_temp.try_as(v_owner, format('select public.admin_set_payroll_roles(%L, %L)', h, '{payroll_admin,payroll_approver}'));
  r := pg_temp.run_as(h, 'select public.payroll_context()');
  perform pg_temp.ok(s = '' and r -> 'roles' = '["payroll_admin","payroll_approver"]'::jsonb, 'one person may hold both roles', s || r::text);
  s := pg_temp.try_as(v_owner, format('select public.admin_set_payroll_roles(%L, %L)', h, '{}'));
  r := pg_temp.run_as(h, 'select public.payroll_context()');
  perform pg_temp.ok(s = '' and r -> 'roles' = '[]'::jsonb, 'an empty list takes the roles away', s || r::text);
  s := pg_temp.try_as(v_owner, format('select public.admin_set_payroll_roles(%L, %L)', b, '{payroll_boss}'));
  perform pg_temp.ok(s = 'invalid_role', 'an unknown role is refused', s);
  s := pg_temp.try_as(v_owner, format('select public.admin_set_payroll_roles(%L, %L)', v_owner, '{payroll_admin}'));
  perform pg_temp.ok(s = 'owner_has_all', 'the owner cannot be given a role (he holds both already)', s);
  r := pg_temp.run_as(v_owner, 'select public.admin_list_payroll_members()');
  perform pg_temp.ok(jsonb_array_length(r) = 1 and r -> 0 ->> 'employee_id' = a::text, 'the owner lists the granted people', r::text);

  -- ---------------------------------------------------------------- who may grant
  s := pg_temp.try_as(h, format('select public.admin_set_payroll_roles(%L, %L)', b, '{payroll_admin}'));
  perform pg_temp.ok(s = 'forbidden', 'an hr_admin cannot grant payroll roles', s);
  s := pg_temp.try_as(a, format('select public.admin_set_payroll_roles(%L, %L)', b, '{payroll_approver}'));
  perform pg_temp.ok(s = 'forbidden', 'a payroll_admin cannot grant payroll roles', s);
  s := pg_temp.try_as(h, 'select public.admin_list_payroll_members()');
  perform pg_temp.ok(s = 'forbidden', 'an hr_admin cannot list payroll members', s);

  -- ---------------------------------------------------------------- the gate used by payroll functions
  s := pg_temp.err(format($q$select set_config('request.jwt.claims', %L, true); select public.require_payroll_role('payroll_admin')$q$,
         jsonb_build_object('sub', a, 'role', 'authenticated')::text));
  perform pg_temp.ok(s = '', 'require_payroll_role lets a payroll_admin in', s);
  perform pg_temp.as_user(a);
  perform pg_temp.ok(public.require_payroll_role('payroll_admin') = v_comp, '... and returns his company');
  s := pg_temp.err('select public.require_payroll_role(''payroll_approver'')');
  perform pg_temp.ok(s = 'forbidden', 'a payroll_admin is not an approver', s);
  perform pg_temp.as_user(b);
  s := pg_temp.err('select public.require_payroll_role(''payroll_admin'')');
  perform pg_temp.ok(s = 'forbidden', 'a plain employee is refused', s);
  perform pg_temp.as_user(v_owner);
  perform pg_temp.ok(public.require_payroll_role('payroll_approver') = v_comp, 'the owner passes as approver');
  perform pg_temp.as_user(a, '{"must_change_password": true}');
  s := pg_temp.err('select public.require_payroll_role(''payroll_admin'')');
  perform pg_temp.ok(s = 'must_change_password', 'a temporary password blocks payroll', s);
  perform pg_temp.as_user(a);
  s := pg_temp.err('select public.require_payroll_role(''payroll_owner'')');
  perform pg_temp.ok(s = 'invalid_role', 'require_payroll_role refuses an unknown role', s);

  -- ---------------------------------------------------------------- another company
  perform pg_temp.as_user(v_owner);
  set local role authenticated;
  v_comp2 := public.platform_create_company('شركة اختبار المرتبات', 'Africa/Tripoli');
  reset role;
  insert into auth.users (id, email, raw_app_meta_data, raw_user_meta_data)
  values (gen_random_uuid(), 'payroll-iso@example.com', jsonb_build_object('company_id', v_comp2), '{"full_name":"مالك شركة أخرى"}')
  returning id into e2;
  update public.company_members set role = 'company_admin' where user_id = e2;
  r := pg_temp.run_as(e2, 'select public.payroll_context()');
  perform pg_temp.ok((r ->> 'company_id')::uuid = v_comp2 and r -> 'roles' = '["payroll_admin","payroll_approver"]'::jsonb,
    'the other owner holds the roles in his own company only', r::text);
  s := pg_temp.try_as(e2, format('select public.admin_set_payroll_roles(%L, %L)', b, '{payroll_admin}'));
  perform pg_temp.ok(s = 'not_found', 'an owner cannot grant a role to an employee of another company', s);
  perform pg_temp.ok(not exists (select 1 from private.payroll_members m where m.user_id = b), '... and nothing is written');
  s := pg_temp.try_as(v_owner, format('select public.admin_set_payroll_roles(%L, %L)', e2, '{payroll_admin}'));
  perform pg_temp.ok(s = 'not_found', '... in both directions', s);
  r := pg_temp.run_as(e2, 'select public.admin_list_payroll_members()');
  perform pg_temp.ok(r = '[]'::jsonb, 'the other owner does not see our payroll members', r::text);
  perform pg_temp.as_user(e2);
  perform pg_temp.ok(public.require_payroll_role('payroll_admin') = v_comp2, 'the gate returns the caller''s own company');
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
