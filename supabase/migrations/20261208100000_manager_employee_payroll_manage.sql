-- Managers can now be given two more powers by the owner (2026-12-08):
-- "payroll.manage" (was "payroll.view") also adds adjustments, closing and reopening;
-- "employees.manage" lets them create, edit, lock and set pay rates for staff accounts.
-- Both reach only role 'staff'; other managers, directors and admins stay out of reach.
alter type public.manager_permission rename value 'payroll.view' to 'payroll.manage';
alter type public.manager_permission add value if not exists 'employees.manage';

-- Permissions are compared as text: a value added above cannot be used as a literal in this transaction.
create function private.has_manager_permission(p_permission text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(private.current_employee_role() = 'manager', false)
    and exists (
      select 1 from public.manager_permissions
      where manager_id = auth.uid() and permission::text = p_permission
    );
$$;

create function private.is_staff(p_employee_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.employees where id = p_employee_id and role = 'staff');
$$;

-- Renaming keeps every pay policy that already calls this function.
alter function private.can_view_payroll() rename to can_manage_payroll;

create or replace function private.can_manage_payroll()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_admin() or private.has_manager_permission('payroll.manage');
$$;

create function private.can_manage_employee(p_employee_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_admin()
    or (private.has_manager_permission('employees.manage') and private.is_staff(p_employee_id));
$$;

create function private.can_adjust_pay_of(p_employee_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_admin()
    or (private.has_manager_permission('payroll.manage') and private.is_staff(p_employee_id));
$$;

revoke execute on function private.has_manager_permission(text) from public, anon;
revoke execute on function private.is_staff(uuid) from public, anon;
revoke execute on function private.can_manage_employee(uuid) from public, anon;
revoke execute on function private.can_adjust_pay_of(uuid) from public, anon;
grant execute on function private.has_manager_permission(text) to authenticated;
grant execute on function private.is_staff(uuid) to authenticated;
grant execute on function private.can_manage_employee(uuid) to authenticated;
grant execute on function private.can_adjust_pay_of(uuid) to authenticated;

-- Employees: the row's role decides, before and after the change, so a manager can never promote anyone.
drop policy "admins insert employees" on public.employees;
create policy "admins and employee managers insert employees"
on public.employees
for insert
to authenticated
with check (
  (select private.is_admin())
  or (role = 'staff' and (select private.has_manager_permission('employees.manage')))
);

drop policy "admins update employees" on public.employees;
create policy "admins and employee managers update employees"
on public.employees
for update
to authenticated
using (
  (select private.is_admin())
  or (role = 'staff' and (select private.has_manager_permission('employees.manage')))
)
with check (
  (select private.is_admin())
  or (role = 'staff' and (select private.has_manager_permission('employees.manage')))
);

-- The pay rate tab lists rates, and inserts and deletes return the row, so employee managers read staff rates too.
drop policy "pay rates readable by payroll viewers and the employee" on public.pay_rates;
create policy "pay rates readable by pay managers and the employee"
on public.pay_rates
for select
to authenticated
using (
  (select private.can_manage_payroll())
  or private.can_manage_employee(employee_id)
  or (employee_id = (select auth.uid()) and (select private.current_employee_role()) is not null)
);

drop policy "admins insert pay rates" on public.pay_rates;
create policy "employee managers insert pay rates"
on public.pay_rates
for insert
to authenticated
with check (private.can_manage_employee(employee_id));

drop policy "admins delete pay rates" on public.pay_rates;
create policy "employee managers delete pay rates"
on public.pay_rates
for delete
to authenticated
using (private.can_manage_employee(employee_id));

drop policy "admins insert pay adjustments" on public.pay_adjustments;
create policy "payroll managers insert pay adjustments"
on public.pay_adjustments
for insert
to authenticated
with check (private.can_adjust_pay_of(employee_id));

drop policy "admins delete pay adjustments" on public.pay_adjustments;
create policy "payroll managers delete pay adjustments"
on public.pay_adjustments
for delete
to authenticated
using (private.can_adjust_pay_of(employee_id));

-- Closing and reopening: same bodies as in 20261026100000_payroll.sql, with the payroll manager check.
create or replace function public.start_payroll_close(p_month date)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status public.payroll_status;
begin
  if not private.can_manage_payroll() then
    raise exception using message = 'forbidden', errcode = '42501';
  end if;
  if extract(day from p_month) <> 1 then
    raise exception using message = 'invalid_month', errcode = 'P0001';
  end if;
  if (p_month + interval '1 month')::date > (now() at time zone 'Asia/Ho_Chi_Minh')::date then
    raise exception using message = 'month_not_ended', errcode = 'P0001';
  end if;

  insert into public.payroll_periods (month) values (p_month) on conflict (month) do nothing;
  select status into v_status from public.payroll_periods where month = p_month for update;
  if v_status = 'closed' then
    raise exception using message = 'month_closed', errcode = 'P0001';
  end if;

  if exists (
    select 1 from public.shifts
    where work_date >= p_month
      and work_date < (p_month + interval '1 month')::date
      and status in ('open', 'missing_checkout', 'pending_review')
  ) then
    raise exception using message = 'blocking_shifts', errcode = 'P0001';
  end if;

  update public.payroll_periods set status = 'closing' where month = p_month;
end;
$$;

create or replace function public.finish_payroll_close(p_month date, p_payslips jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status public.payroll_status;
  v_version integer;
  v_version_id uuid;
begin
  if not private.can_manage_payroll() then
    raise exception using message = 'forbidden', errcode = '42501';
  end if;

  select status into v_status from public.payroll_periods where month = p_month for update;
  if v_status is distinct from 'closing' then
    raise exception using message = 'not_closing', errcode = 'P0001';
  end if;

  select coalesce(max(version), 0) + 1 into v_version from public.payroll_versions where month = p_month;

  insert into public.payroll_versions (month, version, closed_by)
  values (p_month, v_version, auth.uid())
  returning id into v_version_id;

  insert into public.payslips (version_id, employee_id, total, data)
  select v_version_id, (item ->> 'employeeId')::uuid, (item ->> 'total')::bigint, item -> 'data'
  from jsonb_array_elements(p_payslips) as item;

  update public.payroll_periods set status = 'closed', current_version = v_version where month = p_month;

  insert into public.audit_logs (actor_id, action, table_name, row_id, before, after)
  values (
    auth.uid(), 'payroll.closed', 'payroll_periods', p_month::text, null,
    jsonb_build_object('version', v_version, 'payslips', jsonb_array_length(p_payslips))
  );

  return v_version;
end;
$$;

create or replace function public.cancel_payroll_close(p_month date)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.can_manage_payroll() then
    raise exception using message = 'forbidden', errcode = '42501';
  end if;
  update public.payroll_periods set status = 'open' where month = p_month and status = 'closing';
end;
$$;

create or replace function public.reopen_payroll_month(p_month date, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_period public.payroll_periods;
begin
  if not private.can_manage_payroll() then
    raise exception using message = 'forbidden', errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then
    raise exception using message = 'reason_required', errcode = 'P0001';
  end if;

  select * into v_period from public.payroll_periods where month = p_month for update;
  if v_period.status is distinct from 'closed' then
    raise exception using message = 'month_not_closed', errcode = 'P0001';
  end if;

  update public.payroll_versions
  set reopened_by = auth.uid(), reopened_at = now(), reopen_reason = btrim(p_reason)
  where month = p_month and version = v_period.current_version;

  update public.payroll_periods set status = 'open' where month = p_month;

  insert into public.audit_logs (actor_id, action, table_name, row_id, before, after)
  values (
    auth.uid(), 'payroll.reopened', 'payroll_periods', p_month::text,
    jsonb_build_object('version', v_period.current_version),
    jsonb_build_object('reason', btrim(p_reason))
  );
end;
$$;

-- Same body as in 20261104120000_delete_shift_photos_on_close.sql, with the payroll manager check.
create or replace function public.clear_month_shift_photos(p_month date)
returns text[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_end date := (p_month + interval '1 month')::date;
  v_paths text[];
begin
  if not private.can_manage_payroll() then
    raise exception using message = 'forbidden', errcode = '42501';
  end if;
  if not exists (select 1 from public.payroll_periods where month = p_month and status = 'closed') then
    raise exception using message = 'month_not_closed', errcode = 'P0001';
  end if;

  select coalesce(array_agg(path), '{}') into v_paths
  from public.shifts as s
  cross join lateral unnest(array[s.check_in_photo_path, s.check_out_photo_path]) as path
  where s.work_date >= p_month and s.work_date < v_end and path is not null;

  update public.shifts
  set check_in_photo_path = null, check_out_photo_path = null, photos_deleted_at = now()
  where work_date >= p_month and work_date < v_end
    and (check_in_photo_path is not null or check_out_photo_path is not null);

  insert into public.audit_logs (actor_id, action, table_name, row_id, before, after)
  values (
    auth.uid(), 'shift_photos.deleted', 'payroll_periods', p_month::text, null,
    jsonb_build_object('photos', cardinality(v_paths))
  );

  return v_paths;
end;
$$;

-- Whoever closes the month removes its photo files, which storage deletes with RETURNING.
drop policy "shift photos: read via shift or own unreferenced upload" on storage.objects;
create policy "shift photos: read via shift or own unreferenced upload"
on storage.objects for select to authenticated
using (
  bucket_id = 'shift-photos'
  and (
    exists (
      select 1 from public.shifts s
      where s.check_in_photo_path = name or s.check_out_photo_path = name
    )
    or (
      ((storage.foldername(name))[1] = (select auth.uid())::text or (select private.can_manage_payroll()))
      and not exists (select 1 from public.shifts s where s.check_in_photo_path = name or s.check_out_photo_path = name)
    )
  )
);

drop policy "shift photos: admins delete unreferenced photos" on storage.objects;
create policy "shift photos: payroll managers delete unreferenced photos"
on storage.objects for delete to authenticated
using (
  bucket_id = 'shift-photos'
  and (select private.can_manage_payroll())
  and not exists (select 1 from public.shifts s where s.check_in_photo_path = name or s.check_out_photo_path = name)
);
