-- Rollback of phase 31 (payroll roles). Removes only what phase 31 added. The granted roles are lost (they exist nowhere else).
drop function if exists public.admin_set_payroll_roles(uuid, text[]);
drop function if exists public.admin_list_payroll_members();
drop function if exists public.require_payroll_role(text);
drop function if exists public.payroll_context();
drop function if exists private.payroll_roles_of(uuid);
drop table if exists private.payroll_members;
