import type { ManagerPermission } from "@/types/employee";

export const PERMISSION_LABELS: Record<ManagerPermission, string> = {
  "shifts.view": "Xem ca",
  "shifts.review": "Duyệt và từ chối ca",
  "shifts.edit": "Sửa ca và thêm ca thủ công",
  "payroll.manage": "Bảng lương",
  "employees.manage": "Quản lý nhân viên",
};

// The two broad permissions say what they include, so the owner knows what a tick hands over.
export const PERMISSION_HINTS: Partial<Record<ManagerPermission, string>> = {
  "payroll.manage": "Xem, thêm thưởng/trừ, chốt và mở lại tháng.",
  "employees.manage": "Tạo, sửa, khoá, đặt lại mật khẩu, mức lương. Chỉ vai trò Nhân viên.",
};
