import type { Metadata } from "next";
import { MonthlyConfigForm } from "@/components/payroll/monthly-config-form";

// AppShell resolves the session client-side, so this segment never renders on the server shell.
export const instant = false;

export const metadata: Metadata = { title: "Cấu hình tháng" };

export default function MonthlyConfigPage() {
  return (
    <div className="flex flex-col gap-6">
      <h1 className="ui-title">Cấu hình tháng</h1>
      <MonthlyConfigForm />
    </div>
  );
}
