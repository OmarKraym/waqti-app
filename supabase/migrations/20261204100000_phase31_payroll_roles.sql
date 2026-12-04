-- Phase 31: payroll roles (نظام وقتي للمرتبات).
--   Payroll gets its own two roles, kept in Waqti because Waqti owns identity and sign-in:
--     payroll_admin     enters pay data and prepares a payroll cycle
--     payroll_approver  approves and publishes a cycle
--   Rules:
--   * The company owner (company_members.role = 'company_admin') holds both roles, always. He cannot be granted or stripped of them.
--   * Anyone else holds a payroll role only when the owner grants it. An admin level (hr_admin, supervisor, viewer) gives no payroll role:
--     HR does not see money. A person may hold an admin level and payroll roles at the same time (separate table, separate meaning).
--   * The company is never taken from the caller: it comes from auth.uid() (company_members).
--   * A temporary password blocks payroll (must_change_password), like the admin panel.
--   New: private.payroll_members, private.payroll_roles_of(uuid), public.payroll_context(), public.require_payroll_role(text),
--        public.admin_list_payroll_members(), public.admin_set_payroll_roles(uuid, text[]).
--   Nothing existing changes. Does not depend on phase 28.
-- Rollback: 20261204100000_phase31_payroll_roles_ROLLBACK.sql

do $guard$
begin
  if to_regprocedure('public.admin_company_id()') is null
     or to_regprocedure('public.audit_write(uuid, text, text, text, jsonb)') is null
     or to_regclass('public.company_members') is null
     or to_regclass('public.employees') is null then
    raise exception 'phase31: expected objects are missing';
  end if;
end
$guard$;

-- ---------------------------------------------------------------- who holds a payroll role (data, private)
create table if not exists private.payroll_members (
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  role       text not null check (role in ('payroll_admin', 'payroll_approver')),
  granted_by uuid,
  granted_at timestamptz not null default now(),
  primary key (company_id, user_id, role)
);
revoke all on table private.payroll_members from public, anon, authenticated;

-- ---------------------------------------------------------------- the roles of one user, in his own company
create or replace function private.payroll_roles_of(p_user uuid)
returns table (company_id uuid, role text)
language sql
stable
security definer
set search_path = ''
as $$
  select m.company_id, r.role
  from public.company_members m
  cross join (values ('payroll_admin'), ('payroll_approver')) r(role)
  where m.user_id = p_user and m.role = 'company_admin'
  union
  select p.company_id, p.role
  from private.payroll_members p
  join public.company_members m on m.user_id = p.user_id and m.company_id = p.company_id
  where p.user_id = p_user
$$;
revoke all on function private.payroll_roles_of(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- what the payroll app asks at sign-in
create or replace function public.payroll_context()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'user_id', (select auth.uid()),
    'company_id', m.company_id,
    'company_name', c.name,
    'is_owner', coalesce(m.role = 'company_admin', false),
    'must_change_password', coalesce((auth.jwt() -> 'app_metadata' ->> 'must_change_password')::boolean, false),
    'roles', coalesce((select jsonb_agg(x.role order by x.role) from private.payroll_roles_of((select auth.uid())) x
                       where x.company_id = m.company_id), '[]'::jsonb)
  )
  from (select 1) one
  left join public.company_members m on m.user_id = (select auth.uid())
  left join public.companies c on c.id = m.company_id
$$;
revoke all on function public.payroll_context() from public, anon;
grant execute on function public.payroll_context() to authenticated;

-- ---------------------------------------------------------------- the single gate of every payroll function (phase 32+)
create or replace function public.require_payroll_role(p_role text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_company uuid;
begin
  if p_role is null or p_role not in ('payroll_admin', 'payroll_approver') then
    raise exception 'invalid_role' using errcode = '22023';
  end if;
  select x.company_id into v_company
  from private.payroll_roles_of((select auth.uid())) x
  where x.role = p_role
  limit 1;
  if v_company is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if coalesce((auth.jwt() -> 'app_metadata' ->> 'must_change_password')::boolean, false) then
    raise exception 'must_change_password' using errcode = '42501';
  end if;
  return v_company;
end;
$$;
revoke all on function public.require_payroll_role(text) from public, anon, authenticated;

-- ---------------------------------------------------------------- the owner lists and sets payroll roles
create or replace function public.admin_list_payroll_members()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_company uuid := public.admin_company_id();
begin
  if v_company is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('employee_id', e.id, 'full_name', e.full_name, 'employee_number', e.employee_number,
                                        'roles', x.roles) order by e.full_name)
    from (select p.user_id, jsonb_agg(p.role order by p.role) roles
          from private.payroll_members p where p.company_id = v_company group by p.user_id) x
    join public.employees e on e.id = x.user_id and e.company_id = v_company
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_list_payroll_members() from public, anon;
grant execute on function public.admin_list_payroll_members() to authenticated;

create or replace function public.admin_set_payroll_roles(p_employee_id uuid, p_roles text[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_company uuid := public.admin_company_id();
  v_roles text[] := coalesce(p_roles, '{}');
  v_old jsonb;
begin
  if v_company is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if exists (select 1 from unnest(v_roles) r where r is null or r not in ('payroll_admin', 'payroll_approver')) then
    raise exception 'invalid_role' using errcode = '22023';
  end if;
  if not exists (select 1 from public.company_members m where m.user_id = p_employee_id and m.company_id = v_company) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.company_members m where m.user_id = p_employee_id and m.role = 'company_admin') then
    raise exception 'owner_has_all' using errcode = '22023';
  end if;
  select coalesce(jsonb_agg(p.role order by p.role), '[]'::jsonb) into v_old
  from private.payroll_members p where p.company_id = v_company and p.user_id = p_employee_id;
  delete from private.payroll_members p
  where p.company_id = v_company and p.user_id = p_employee_id and p.role <> all (v_roles);
  insert into private.payroll_members (company_id, user_id, role, granted_by)
  select distinct v_company, p_employee_id, r, (select auth.uid()) from unnest(v_roles) r
  on conflict do nothing;
  perform public.audit_write(v_company, 'payroll_roles_set', 'employee', p_employee_id::text,
    jsonb_build_object('old', v_old, 'new', (select coalesce(jsonb_agg(distinct r order by r), '[]'::jsonb) from unnest(v_roles) r)));
  return (select coalesce(jsonb_agg(p.role order by p.role), '[]'::jsonb)
          from private.payroll_members p where p.company_id = v_company and p.user_id = p_employee_id);
end;
$$;
revoke all on function public.admin_set_payroll_roles(uuid, text[]) from public, anon;
grant execute on function public.admin_set_payroll_roles(uuid, text[]) to authenticated;
