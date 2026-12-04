-- Rollback of phase 32 (payroll schema). Drops the whole schema and everything in it.
-- Safe only before phase 33 uploads data: after that, export the data first.
do $guard$
begin
  if to_regclass('payroll.employee_pay') is not null and exists (select 1 from payroll.employee_pay) then
    raise exception 'phase32 rollback: payroll.employee_pay holds data; export it before dropping the schema';
  end if;
end
$guard$;
drop schema if exists payroll cascade;
