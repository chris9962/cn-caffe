begin;
create extension if not exists pgtap with schema extensions;
select plan(30);

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'pa@test.local'),
  ('00000000-0000-0000-0000-0000000000a2', 'pm@test.local'),
  ('00000000-0000-0000-0000-0000000000a3', 'ps@test.local'),
  ('00000000-0000-0000-0000-0000000000a4', 'pt@test.local'),
  ('00000000-0000-0000-0000-0000000000a5', 'pv@test.local');

insert into public.employees (id, full_name, phone, role, requires_attendance) values
  ('00000000-0000-0000-0000-0000000000a1', 'Admin', '84100000001', 'admin', false),
  ('00000000-0000-0000-0000-0000000000a2', 'Manager', '84100000002', 'manager', true),
  ('00000000-0000-0000-0000-0000000000a3', 'Staff S', '84100000003', 'staff', true),
  ('00000000-0000-0000-0000-0000000000a4', 'Staff T', '84100000004', 'staff', true),
  ('00000000-0000-0000-0000-0000000000a5', 'Payroll Manager', '84100000005', 'manager', true);

insert into public.manager_permissions (manager_id, permission) values
  ('00000000-0000-0000-0000-0000000000a5', 'payroll.manage');

insert into public.pay_rates (employee_id, employment_type, amount, effective_from) values
  ('00000000-0000-0000-0000-0000000000a3', 'part_time', 25000, '2024-01-01'),
  ('00000000-0000-0000-0000-0000000000a4', 'part_time', 26000, '2024-01-01');

insert into public.pay_adjustments (employee_id, month, amount, note) values
  ('00000000-0000-0000-0000-0000000000a3', '2024-05-01', 1000, 'Thưởng'),
  ('00000000-0000-0000-0000-0000000000a4', '2024-05-01', 2000, 'Thưởng');

-- A May shift with both photos, inserted while the month is still open.
insert into public.branches (id, name, latitude, longitude, radius_m, is_active) values
  ('00000000-0000-0000-0000-0000000000b1', 'B1', 10.7769, 106.7009, 100, true);
insert into public.shifts (
  id, employee_id, branch_id, work_date, status, source, check_in_at, check_out_at,
  check_in_photo_path, check_out_photo_path, created_by
) values (
  '00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000b1',
  '2024-05-10', 'valid', 'check_in', '2024-05-10 08:00+07', '2024-05-10 12:00+07',
  '00000000-0000-0000-0000-0000000000a3/in.jpg', '00000000-0000-0000-0000-0000000000a3/out.jpg',
  '00000000-0000-0000-0000-0000000000a3'
);

-- Two closed versions of May 2024: staff may see only their own row of the current one.
insert into public.payroll_periods (month, status, current_version) values ('2024-05-01', 'closed', 2);
insert into public.payroll_versions (id, month, version) values
  ('00000000-0000-0000-0000-0000000000f1', '2024-05-01', 1),
  ('00000000-0000-0000-0000-0000000000f2', '2024-05-01', 2);
insert into public.payslips (version_id, employee_id, total, data) values
  ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000a3', 1, '{}'),
  ('00000000-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000000a3', 2, '{}'),
  ('00000000-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000000a4', 3, '{}');

-- Clearing photos is the only change a closed month's shift accepts.
select throws_ok(
  $$update public.shifts set status = 'rejected' where id = '00000000-0000-0000-0000-0000000000c1'$$,
  'P0001', 'month_closed', 'a closed month refuses shift changes'
);
select throws_ok(
  $$update public.shifts set check_in_photo_path = null, status = 'rejected', photos_deleted_at = now()
    where id = '00000000-0000-0000-0000-0000000000c1'$$,
  'P0001', 'month_closed', 'clearing photos cannot carry other shift changes'
);

-- Staff S
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000a3', 'role', 'authenticated')::text, true);

select results_eq('select amount from public.pay_rates', array[25000], 'staff read only their own pay rates');
select results_eq('select amount from public.pay_adjustments', array[1000], 'staff read only their own adjustments');
select results_eq('select total from public.payslips', array[2::bigint], 'staff read only their payslip of the current version');
select is_empty('select 1 from public.payroll_versions', 'staff cannot read payroll versions');
select throws_ok(
  $$insert into public.pay_rates (employee_id, employment_type, amount, effective_from)
    values ('00000000-0000-0000-0000-0000000000a3', 'part_time', 99999, '2024-06-01')$$,
  '42501', null, 'staff cannot add pay rates'
);
select throws_ok($$select public.start_payroll_close('2024-04-01')$$, '42501', 'forbidden', 'staff cannot close a month');
select throws_ok($$select public.clear_month_shift_photos('2024-05-01')$$, '42501', 'forbidden', 'staff cannot delete a month''s photos');
reset role;

-- Manager: shift permissions never include pay.
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000a2', 'role', 'authenticated')::text, true);

select is_empty('select 1 from public.pay_rates', 'managers cannot read other people''s pay rates');
select is_empty('select 1 from public.payslips', 'managers cannot read other people''s payslips');
reset role;

-- Manager with payroll.manage: reads pay, adjusts staff pay, closes and reopens months.
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000a5', 'role', 'authenticated')::text, true);

select results_eq(
  $$select count(*)::int from public.pay_rates where employee_id in ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a4')$$,
  array[2],
  'a payroll manager reads everyone''s pay rates'
);
select results_eq(
  $$select count(*)::int from public.payslips where version_id = '00000000-0000-0000-0000-0000000000f2'$$,
  array[2],
  'a payroll manager reads every payslip'
);
select lives_ok(
  $$insert into public.pay_adjustments (employee_id, month, amount, note)
    values ('00000000-0000-0000-0000-0000000000a3', '2024-06-01', 5, 'Thử')$$,
  'a payroll manager adds an adjustment for staff'
);
select throws_ok(
  $$insert into public.pay_adjustments (employee_id, month, amount, note)
    values ('00000000-0000-0000-0000-0000000000a2', '2024-06-01', 5, 'Thử')$$,
  '42501', null, 'a payroll manager cannot add adjustments for another manager'
);
select throws_ok(
  $$insert into public.pay_adjustments (employee_id, month, amount, note)
    values ('00000000-0000-0000-0000-0000000000a5', '2024-06-01', 5, 'Thử')$$,
  '42501', null, 'a payroll manager cannot add adjustments for themselves'
);
select throws_ok(
  $$insert into public.pay_rates (employee_id, employment_type, amount, effective_from)
    values ('00000000-0000-0000-0000-0000000000a3', 'part_time', 99999, '2024-06-01')$$,
  '42501', null, 'payroll.manage alone does not add pay rates'
);
select lives_ok($$select public.start_payroll_close('2024-04-01')$$, 'a payroll manager starts closing a month');
select lives_ok($$select public.cancel_payroll_close('2024-04-01')$$, 'a payroll manager cancels a close');
reset role;

-- Admin
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000a1', 'role', 'authenticated')::text, true);

select results_eq(
  $$select count(*)::int from public.payslips
    where version_id in ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000f2')$$,
  array[3],
  'admins read every payslip of every version'
);
select throws_ok(
  $$insert into public.pay_adjustments (employee_id, month, amount, note)
    values ('00000000-0000-0000-0000-0000000000a3', '2024-05-01', 5, 'Muộn')$$,
  'P0001', 'month_closed', 'a closed month refuses new adjustments'
);
select throws_ok(
  $$delete from public.pay_adjustments where month = '2024-05-01'$$,
  'P0001', 'month_closed', 'a closed month refuses deleting adjustments'
);
select throws_ok(
  $$select public.clear_month_shift_photos('2024-06-01')$$,
  'P0001', 'month_not_closed', 'only a closed month''s photos can be deleted'
);
select results_eq(
  $$select public.clear_month_shift_photos('2024-05-01')$$,
  $$values (array['00000000-0000-0000-0000-0000000000a3/in.jpg', '00000000-0000-0000-0000-0000000000a3/out.jpg'])$$,
  'clearing a closed month returns the paths of its photos'
);
select results_eq(
  $$select check_in_photo_path is null and check_out_photo_path is null and photos_deleted_at is not null
    from public.shifts where id = '00000000-0000-0000-0000-0000000000c1'$$,
  array[true],
  'the shift loses its photo paths and records when they were deleted'
);
select throws_ok($$select public.reopen_payroll_month('2024-05-01', '  ')$$, 'P0001', 'reason_required', 'reopening needs a reason');
select lives_ok($$select public.reopen_payroll_month('2024-05-01', 'Sửa thưởng')$$, 'an admin reopens a closed month');
select results_eq(
  $$select reopen_reason from public.payroll_versions where month = '2024-05-01' and version = 2$$,
  array['Sửa thưởng'],
  'the reopened version keeps the reason'
);
reset role;

-- After the reopen the staff member no longer sees a stored payslip for May.
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000a3', 'role', 'authenticated')::text, true);
select is_empty('select 1 from public.payslips', 'a reopened month hides its payslips from staff');
reset role;

select results_eq(
  $$select action from public.audit_logs where row_id = '2024-05-01' order by id$$,
  array['shift_photos.deleted', 'payroll.reopened'],
  'deleting photos and reopening are written to the audit log'
);

select * from finish();
rollback;
