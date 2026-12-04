-- Phase 32: the payroll schema (نظام وقتي للمرتبات). Payroll owns every money fact; this phase only creates the place for it.
--   * Schema `payroll`, not exposed to clients: no usage for anon/authenticated, RLS on every table with no policy (deny all).
--     Phase 33+ adds SECURITY DEFINER functions in `public` (payroll_*) that take the company from public.require_payroll_role().
--   * Every table carries tenant_id (= public.companies.id). Tenant consistency between payroll tables is declarative:
--     each parent has unique (tenant_id, id) and each child points at it with (tenant_id, <fk>), so a row can never point
--     into another company. employee_pay is checked by a trigger against public.employees.company_id (that table is not touched).
--   * Zaameet's subsidiaries and branches are internal: payroll.legal_entities / payroll.branches (decision ق2), not tenants.
--   * legacy_id = the id in the local SQLite file, for the one-time upload of phase 33 (unique per tenant when set).
--   * payroll.audit_log is append-only; a trigger on every other table writes before/after and the actor (auth.uid()).
-- Rollback: 20261204110000_phase32_payroll_schema_ROLLBACK.sql (drops the schema: only safe before phase 33 puts data in it)

do $guard$
begin
  if to_regclass('public.companies') is null or to_regclass('public.employees') is null then
    raise exception 'phase32: expected objects are missing';
  end if;
  if to_regnamespace('payroll') is not null then
    raise exception 'phase32: schema payroll exists already';
  end if;
end
$guard$;

create schema payroll;
revoke all on schema payroll from public, anon, authenticated;

-- ---------------------------------------------------------------- organisation inside the tenant
create table payroll.legal_entities (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.companies(id) on delete cascade,
  legacy_id int,
  name text not null check (length(name) between 1 and 120),
  is_holding boolean not null default false,
  header_title text, address text, tax_number text, logo_base64 text,
  apply_social_security boolean not null default true,
  apply_income_tax boolean not null default true,
  created_at timestamptz not null default now(),
  unique (tenant_id, id), unique (tenant_id, name), unique (tenant_id, legacy_id)
);

create table payroll.branches (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  legal_entity_id uuid not null,
  legacy_id int,
  name text not null check (length(name) between 1 and 120),
  address text,
  unique (tenant_id, id), unique (legal_entity_id, name), unique (tenant_id, legacy_id),
  foreign key (tenant_id, legal_entity_id) references payroll.legal_entities (tenant_id, id) on delete cascade
);

create table payroll.categories (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.companies(id) on delete cascade,
  legacy_id int,
  name text not null check (length(name) between 1 and 60),
  policy jsonb not null default '{}'::jsonb,
  sort_order int not null default 0,
  unique (tenant_id, id), unique (tenant_id, name), unique (tenant_id, legacy_id)
);

-- ---------------------------------------------------------------- the money side of an employee (identity stays in public.employees)
create table payroll.employee_pay (
  employee_id uuid primary key references public.employees(id) on delete restrict,
  tenant_id uuid not null references public.companies(id) on delete cascade,
  legacy_id int,
  legal_entity_id uuid not null,
  branch_id uuid,
  category_id uuid,
  center_code text not null, emp_code text not null, full_code text not null,
  status text not null default 'نشط', resignation_date date,
  nationality text, marital_status text not null default 'أعزب', dependents_count int not null default 0 check (dependents_count >= 0),
  national_id text, passport_no text,
  work_type text not null default 'نظامي', daily_work_hours numeric(5,2) not null default 8, grade text,
  basic_salary numeric(14,3) not null default 0 check (basic_salary >= 0),
  allowance_type text, fixed_allowance_value numeric(14,3) not null default 0,
  subject_to_evaluation boolean not null default false,
  bank_transfer_enabled boolean not null default false,
  bank_percent numeric(6,3), bank_base text check (bank_base in ('basic', 'net')),
  bank_name text, account_number text,
  ss_exempt boolean not null default false, tax_exempt boolean not null default false,
  previous_center_code text,
  schedule jsonb, late_grace_min int, early_grace_min int, day_exceptions jsonb not null default '{}'::jsonb,
  attendance_source text not null default 'punches' check (attendance_source in ('manual', 'punches')),
  updated_at timestamptz not null default now(),
  unique (tenant_id, employee_id), unique (tenant_id, full_code), unique (tenant_id, legacy_id),
  foreign key (tenant_id, legal_entity_id) references payroll.legal_entities (tenant_id, id),
  foreign key (tenant_id, branch_id) references payroll.branches (tenant_id, id),
  foreign key (tenant_id, category_id) references payroll.categories (tenant_id, id)
);

create table payroll.employee_pay_components (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  employee_id uuid not null,
  name text not null,
  amount numeric(14,3) not null default 0,
  foreign key (tenant_id, employee_id) references payroll.employee_pay (tenant_id, employee_id) on delete cascade
);

-- ---------------------------------------------------------------- rules and policy
create table payroll.rules (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.companies(id) on delete cascade,
  legacy_id int,
  rule_name text not null,
  rule_type text not null check (rule_type in ('earning', 'deduction', 'employer_contribution')),
  calculation_method text not null check (calculation_method in ('percentage', 'fixed', 'formula')),
  value numeric(14,4) not null default 0,
  percentage_base text not null default 'basic_salary',
  formula_expression text,
  is_active boolean not null default true,
  apply_to_all boolean not null default true,
  sort_order int not null default 0,
  unique (tenant_id, id), unique (tenant_id, legacy_id)
);

create table payroll.employee_rules (
  tenant_id uuid not null,
  rule_id uuid not null,
  employee_id uuid not null,
  primary key (rule_id, employee_id),
  foreign key (tenant_id, rule_id) references payroll.rules (tenant_id, id) on delete cascade,
  foreign key (tenant_id, employee_id) references payroll.employee_pay (tenant_id, employee_id) on delete cascade
);

create table payroll.policy_versions (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.companies(id) on delete cascade,
  version int not null check (version >= 1),
  effective_from date not null,
  settings jsonb not null check (jsonb_typeof(settings) = 'object'),
  created_by uuid,
  created_at timestamptz not null default now(),
  unique (tenant_id, id), unique (tenant_id, version)
);

-- ---------------------------------------------------------------- cycles
create table payroll.cycles (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.companies(id) on delete cascade,
  legacy_id int,
  month text not null check (month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  period_start date not null, period_end date not null check (period_end >= period_start),
  status text not null default 'draft' check (status in ('draft', 'approved', 'published', 'revoked')),
  policy_version_id uuid,
  policy_snapshot jsonb not null default '{}'::jsonb,
  prepared_by uuid, approved_by uuid, approved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (tenant_id, id), unique (tenant_id, legacy_id),
  foreign key (tenant_id, policy_version_id) references payroll.policy_versions (tenant_id, id)
);
create unique index cycles_one_live_per_month on payroll.cycles (tenant_id, month) where status <> 'revoked';

create table payroll.cycle_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  cycle_id uuid not null,
  employee_id uuid not null,
  legacy_id int,
  data jsonb not null check (jsonb_typeof(data) = 'object'),
  net numeric(14,3) not null default 0,
  unique (cycle_id, employee_id), unique (tenant_id, legacy_id),
  foreign key (tenant_id, cycle_id) references payroll.cycles (tenant_id, id) on delete cascade,
  foreign key (tenant_id, employee_id) references payroll.employee_pay (tenant_id, employee_id)
);

-- days typed by hand in payroll (attendance stays a payroll input until the absence move, decision ق4)
create table payroll.attendance_overrides (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  employee_id uuid not null,
  work_date date not null,
  data jsonb not null check (jsonb_typeof(data) = 'object'),
  unique (employee_id, work_date),
  foreign key (tenant_id, employee_id) references payroll.employee_pay (tenant_id, employee_id) on delete cascade
);

-- ---------------------------------------------------------------- audit (append-only)
create table payroll.audit_log (
  id bigint generated always as identity primary key,
  tenant_id uuid not null,
  at timestamptz not null default now(),
  actor uuid,
  tbl text not null,
  op text not null check (op in ('INSERT', 'UPDATE', 'DELETE')),
  row_key text,
  before jsonb,
  after jsonb
);
create index audit_log_tenant_at on payroll.audit_log (tenant_id, at desc);

create function payroll.audit_row()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  v_new jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
  v_row jsonb := coalesce(v_new, v_old);
begin
  insert into payroll.audit_log (tenant_id, actor, tbl, op, row_key, before, after)
  values ((v_row ->> 'tenant_id')::uuid, (select auth.uid()), tg_table_name, tg_op,
          coalesce(v_row ->> 'id', v_row ->> 'employee_id', concat_ws(':', v_row ->> 'rule_id', v_row ->> 'employee_id')),
          v_old, v_new);
  return null;
end;
$$;

create function payroll.audit_log_is_append_only()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'audit_log_append_only' using errcode = '42501';
end;
$$;
create trigger audit_log_no_change before update or delete on payroll.audit_log
  for each row execute function payroll.audit_log_is_append_only();
create trigger audit_log_no_truncate before truncate on payroll.audit_log
  for each statement execute function payroll.audit_log_is_append_only();

-- employee_pay must belong to the employee's own company
create function payroll.employee_pay_tenant_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.employees e where e.id = new.employee_id and e.company_id = new.tenant_id) then
    raise exception 'tenant_mismatch' using errcode = '23514';
  end if;
  new.updated_at := now();
  return new;
end;
$$;
create trigger employee_pay_tenant before insert or update on payroll.employee_pay
  for each row execute function payroll.employee_pay_tenant_check();

do $audit$
declare t text;
begin
  foreach t in array array['legal_entities', 'branches', 'categories', 'employee_pay', 'employee_pay_components', 'rules',
                           'employee_rules', 'policy_versions', 'cycles', 'cycle_items', 'attendance_overrides'] loop
    execute format('alter table payroll.%I enable row level security', t);
    execute format('revoke all on table payroll.%I from public, anon, authenticated', t);
    execute format('create trigger audit after insert or update or delete on payroll.%I for each row execute function payroll.audit_row()', t);
  end loop;
end
$audit$;
alter table payroll.audit_log enable row level security;
revoke all on table payroll.audit_log from public, anon, authenticated;
revoke all on all functions in schema payroll from public, anon, authenticated;
revoke all on all sequences in schema payroll from public, anon, authenticated;
