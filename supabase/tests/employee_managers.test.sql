begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000e1', 'ed@test.local'),
  ('00000000-0000-0000-0000-0000000000e2', 'em@test.local'),
  ('00000000-0000-0000-0000-0000000000e3', 'eo@test.local'),
  ('00000000-0000-0000-0000-0000000000e4', 'en@test.local'),
  ('00000000-0000-0000-0000-0000000000e5', 'es@test.local'),
  ('00000000-0000-0000-0000-0000000000e6', 'enew@test.local'),
  ('00000000-0000-0000-0000-0000000000e7', 'enewm@test.local');

insert into public.employees (id, full_name, phone, role, requires_attendance) values
  ('00000000-0000-0000-0000-0000000000e1', 'Director', '84200000001', 'director', false),
  ('00000000-0000-0000-0000-0000000000e2', 'Employee Manager', '84200000002', 'manager', true),
  ('00000000-0000-0000-0000-0000000000e3', 'Other Manager', '84200000003', 'manager', true),
  ('00000000-0000-0000-0000-0000000000e4', 'Plain Manager', '84200000004', 'manager', true),
  ('00000000-0000-0000-0000-0000000000e5', 'Staff', '84200000005', 'staff', true);

insert into public.manager_permissions (manager_id, permission) values
  ('00000000-0000-0000-0000-0000000000e2', 'employees.manage');

insert into public.pay_rates (id, employee_id, employment_type, amount, effective_from) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000e5', 'part_time', 25000, '2024-01-01');

-- Manager with employees.manage
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000e2', 'role', 'authenticated')::text, true);

select results_eq(
  $$with changed as (
    update public.employees set full_name = 'Staff 2' where id = '00000000-0000-0000-0000-0000000000e5' returning 1
  ) select count(*)::int from changed$$,
  array[1],
  'an employee manager edits a staff account'
);
select results_eq(
  $$with changed as (
    update public.employees set full_name = 'X'
    where id in ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000e2', '00000000-0000-0000-0000-0000000000e3')
    returning 1
  ) select count(*)::int from changed$$,
  array[0],
  'an employee manager cannot edit the director, another manager or themselves'
);
select throws_ok(
  $$update public.employees set role = 'manager' where id = '00000000-0000-0000-0000-0000000000e5'$$,
  '42501', null, 'an employee manager cannot promote staff'
);
select lives_ok(
  $$insert into public.employees (id, full_name, phone, role)
    values ('00000000-0000-0000-0000-0000000000e6', 'New Staff', '84200000006', 'staff')$$,
  'an employee manager creates a staff account'
);
select throws_ok(
  $$insert into public.employees (id, full_name, phone, role)
    values ('00000000-0000-0000-0000-0000000000e7', 'New Manager', '84200000007', 'manager')$$,
  '42501', null, 'an employee manager cannot create a manager account'
);
select lives_ok(
  $$insert into public.pay_rates (employee_id, employment_type, amount, effective_from)
    values ('00000000-0000-0000-0000-0000000000e5', 'part_time', 27000, '2024-06-01')$$,
  'an employee manager adds a pay rate for staff'
);
select throws_ok(
  $$insert into public.pay_rates (employee_id, employment_type, amount, effective_from)
    values ('00000000-0000-0000-0000-0000000000e2', 'part_time', 99000, '2024-06-01')$$,
  '42501', null, 'an employee manager cannot set their own pay rate'
);
select throws_ok(
  $$insert into public.pay_rates (employee_id, employment_type, amount, effective_from)
    values ('00000000-0000-0000-0000-0000000000e3', 'part_time', 99000, '2024-06-01')$$,
  '42501', null, 'an employee manager cannot set another manager''s pay rate'
);
select results_eq(
  $$with removed as (
    delete from public.pay_rates where id = '00000000-0000-0000-0000-0000000000d1' returning 1
  ) select count(*)::int from removed$$,
  array[1],
  'an employee manager deletes a staff pay rate'
);
select throws_ok(
  $$insert into public.pay_adjustments (employee_id, month, amount, note)
    values ('00000000-0000-0000-0000-0000000000e5', '2024-06-01', 1000, 'Thưởng')$$,
  '42501', null, 'employees.manage alone does not add adjustments'
);
select throws_ok($$select public.start_payroll_close('2024-04-01')$$, '42501', 'forbidden', 'employees.manage alone does not close a month');
reset role;

-- Manager without employees.manage
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000e4', 'role', 'authenticated')::text, true);

select results_eq(
  $$with changed as (
    update public.employees set full_name = 'X' where id = '00000000-0000-0000-0000-0000000000e5' returning 1
  ) select count(*)::int from changed$$,
  array[0],
  'a manager without the permission cannot edit staff'
);
select throws_ok(
  $$insert into public.pay_rates (employee_id, employment_type, amount, effective_from)
    values ('00000000-0000-0000-0000-0000000000e5', 'part_time', 30000, '2024-07-01')$$,
  '42501', null, 'a manager without the permission cannot add pay rates'
);
reset role;

-- Director
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000e1', 'role', 'authenticated')::text, true);

select results_eq(
  $$with changed as (
    update public.employees set full_name = 'Manager 3' where id = '00000000-0000-0000-0000-0000000000e3' returning 1
  ) select count(*)::int from changed$$,
  array[1],
  'the director still edits managers'
);
reset role;

select * from finish();
rollback;
