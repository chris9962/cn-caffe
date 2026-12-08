import { createClient } from "@/lib/supabase/server";
import type { Employee, EmployeeRole, ManagerPermission } from "@/types/employee";
import { dbErrorResponse, errorResponse } from "./errors";
import { EMPLOYEE_COLUMNS, toEmployee } from "./mappers";

export type ServerClient = Awaited<ReturnType<typeof createClient>>;

export type AuthResult = { supabase: ServerClient; employee: Employee } | { response: Response };

export async function requireEmployee(): Promise<AuthResult> {
  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  const userId = data?.claims.sub;
  if (!userId) return { response: errorResponse(401, "Bạn cần đăng nhập.") };

  // Locking does not revoke tokens, so a locked employee still has valid claims; their row decides.
  const { data: row, error } = await supabase
    .from("employees")
    .select(EMPLOYEE_COLUMNS)
    .eq("id", userId)
    .maybeSingle();
  if (error) return { response: dbErrorResponse(error) };
  if (!row?.is_active) return { response: errorResponse(401, "Bạn cần đăng nhập.") };

  return { supabase, employee: toEmployee(row) };
}

export async function requireAdmin(): Promise<AuthResult> {
  const auth = await requireEmployee();
  if ("response" in auth) return auth;
  if (auth.employee.role !== "admin" && auth.employee.role !== "director") {
    return { response: errorResponse(403, "Bạn không có quyền thực hiện thao tác này.") };
  }
  return auth;
}

export type ManagerAuthResult =
  | { supabase: ServerClient; employee: Employee; isAdmin: boolean }
  | { response: Response };

export async function hasManagerPermission(
  supabase: ServerClient,
  employee: Employee,
  permission: ManagerPermission,
): Promise<boolean | Response> {
  if (employee.role !== "manager") return false;
  const { data, error } = await supabase
    .from("manager_permissions")
    .select("permission")
    .eq("manager_id", employee.id)
    .eq("permission", permission)
    .maybeSingle();
  if (error) return dbErrorResponse(error);
  return data !== null;
}

async function requireAdminOrPermission(permission: ManagerPermission): Promise<ManagerAuthResult> {
  const auth = await requireEmployee();
  if ("response" in auth) return auth;
  if (auth.employee.role === "admin" || auth.employee.role === "director") return { ...auth, isAdmin: true };
  const allowed = await hasManagerPermission(auth.supabase, auth.employee, permission);
  if (allowed instanceof Response) return { response: allowed };
  if (!allowed) return { response: errorResponse(403, "Bạn không có quyền thực hiện thao tác này.") };
  return { ...auth, isAdmin: false };
}

// Admins and directors, plus managers given "payroll.manage": they view, adjust, close and reopen payroll.
export function requirePayrollManager() {
  return requireAdminOrPermission("payroll.manage");
}

// Admins and directors, plus managers given "employees.manage", who only reach staff accounts.
export function requireEmployeeManager() {
  return requireAdminOrPermission("employees.manage");
}

// Managers act only on staff; the database policies enforce the same rule.
export function canManageRole(auth: { isAdmin: boolean }, role: EmployeeRole) {
  return auth.isAdmin || role === "staff";
}

// Returns null when the employee does not exist.
export async function findEmployeeRole(supabase: ServerClient, id: string): Promise<EmployeeRole | null | Response> {
  const { data, error } = await supabase.from("employees").select("role").eq("id", id).maybeSingle();
  if (error) return dbErrorResponse(error);
  return (data?.role as EmployeeRole | undefined) ?? null;
}

export async function requireAttendanceEmployee(): Promise<AuthResult> {
  const auth = await requireEmployee();
  if ("response" in auth) return auth;
  if (!auth.employee.requiresAttendance) {
    return { response: errorResponse(403, "Tài khoản này không cần chấm công.") };
  }
  return auth;
}
