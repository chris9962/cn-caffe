import { loadCurrentUser } from "@/app/api/_lib/current-user";
import { dbErrorResponse, errorResponse } from "@/app/api/_lib/errors";
import { EMPLOYEE_COLUMNS, toEmployee } from "@/app/api/_lib/mappers";
import { normalizePhone, phoneToEmail } from "@/lib/auth/phone";
import { homePath } from "@/lib/employees/home";
import { createClient } from "@/lib/supabase/server";

const INVALID_LOGIN = "Số điện thoại hoặc mật khẩu không đúng, hoặc tài khoản đã bị khoá.";

export async function POST(request: Request) {
  const { phone, password } = await request.json().catch(() => ({}));
  const normalizedPhone = typeof phone === "string" ? normalizePhone(phone) : null;
  if (!normalizedPhone) return errorResponse(400, "Số điện thoại phải có 10 chữ số và bắt đầu bằng 0.");

  const supabase = await createClient();
  const { data, error } = await supabase.auth.signInWithPassword({
    email: phoneToEmail(normalizedPhone),
    password,
  });
  if (error) {
    // Auth reports a ban even when the password is wrong, so a separate "locked" message would tell a stranger
    // which phone numbers belong to locked accounts. One message covers both cases.
    console.error(error);
    return errorResponse(401, INVALID_LOGIN);
  }

  const { data: row, error: rowError } = await supabase
    .from("employees")
    .select(EMPLOYEE_COLUMNS)
    .eq("id", data.user.id)
    .maybeSingle();
  if (rowError) return dbErrorResponse(rowError);
  // Without an active row every page reports the session problem, so any start page will do.
  if (!row?.is_active) return Response.json({ home: "/check-in" });

  const currentUser = await loadCurrentUser(supabase, toEmployee(row));
  if (currentUser instanceof Response) return currentUser;
  return Response.json({ home: homePath(currentUser) });
}
