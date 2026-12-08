"use client";

import { useState, type FormEvent } from "react";
import { ErrorMessage } from "@/components/ui/error-message";
import { Skeleton, SkeletonRegion } from "@/components/ui/skeleton";
import { useFetch } from "@/hooks/use-fetch";
import { useMutation } from "@/hooks/use-mutation";
import { useToast } from "@/hooks/use-toast";
import { PERMISSION_HINTS, PERMISSION_LABELS } from "@/lib/employees/permission-labels";
import type { Branch } from "@/types/branch";
import type { ManagerPermission } from "@/types/employee";

type ManagerAccess = { branchIds: string[]; permissions: ManagerPermission[] };

const PERMISSIONS = Object.keys(PERMISSION_LABELS) as ManagerPermission[];

const checkboxClass =
  "size-4 accent-[var(--accent)] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--accent)]";

function toggle<T>(list: T[], item: T, checked: boolean) {
  return checked ? [...list, item] : list.filter((value) => value !== item);
}

function ManagerAccessFields({
  managerId,
  branches,
  initial,
}: {
  managerId: string;
  branches: Branch[];
  initial: ManagerAccess;
}) {
  const { mutate, isPending, error } = useMutation();
  const [branchIds, setBranchIds] = useState(initial.branchIds);
  const [permissions, setPermissions] = useState(initial.permissions);
  const showToast = useToast();

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    try {
      await mutate(`/api/admin/managers/${managerId}/access`, {
        method: "PUT",
        body: { branchIds, permissions },
      });
    } catch {
      return;
    }
    showToast("Đã lưu phân quyền.");
  }

  return (
    <form onSubmit={handleSubmit} className="flex flex-col gap-5">
      <fieldset className="flex flex-col gap-2">
        <legend className="ui-label mb-2">Chi nhánh phụ trách</legend>
        {branches.map((branch) => (
          <label key={branch.id} className="flex items-center gap-2">
            <input
              type="checkbox"
              checked={branchIds.includes(branch.id)}
              onChange={(event) => setBranchIds(toggle(branchIds, branch.id, event.target.checked))}
              className={checkboxClass}
            />
            {branch.isActive ? branch.name : `${branch.name} (ngừng hoạt động)`}
          </label>
        ))}
      </fieldset>
      <fieldset className="flex flex-col gap-2">
        <legend className="ui-label mb-2">Quyền</legend>
        {PERMISSIONS.map((permission) => {
          const hint = PERMISSION_HINTS[permission];
          const hintId = `permission-hint-${permission.replace(".", "-")}`;
          return (
            <div key={permission}>
              <label className="flex items-center gap-2">
                <input
                  type="checkbox"
                  checked={permissions.includes(permission)}
                  onChange={(event) => setPermissions(toggle(permissions, permission, event.target.checked))}
                  aria-describedby={hint ? hintId : undefined}
                  className={checkboxClass}
                />
                {PERMISSION_LABELS[permission]}
              </label>
              {hint && (
                <p id={hintId} className="ml-6 text-sm text-[var(--muted)]">
                  {hint}
                </p>
              )}
            </div>
          );
        })}
      </fieldset>
      {error && <ErrorMessage message={error} />}
      <button
        type="submit"
        disabled={isPending}
        className="ui-btn"
      >
        Lưu phân quyền
      </button>
    </form>
  );
}

export function ManagerAccessForm({ managerId }: { managerId: string }) {
  const branches = useFetch<Branch[]>("/api/admin/branches");
  const access = useFetch<ManagerAccess>(`/api/admin/managers/${managerId}/access`);

  return (
    <section aria-labelledby="manager-access-heading" className="ui-card flex max-w-2xl flex-col gap-4">
      <h2 id="manager-access-heading" className="ui-heading">
        Phân quyền quản lý
      </h2>
      {branches.error || access.error ? (
        <ErrorMessage message={(branches.error ?? access.error) as string} />
      ) : branches.data && access.data ? (
        <ManagerAccessFields
          key={managerId}
          managerId={managerId}
          branches={branches.data}
          initial={access.data}
        />
      ) : (
        <SkeletonRegion label="Đang tải phân quyền" className="flex flex-col gap-5">
          {Array.from({ length: 2 }, (_, group) => (
            <div key={group} className="flex flex-col gap-3">
              <Skeleton className="mb-1 h-4 w-32" />
              {Array.from({ length: 3 }, (_, row) => (
                <div key={row} className="flex items-center gap-2">
                  <Skeleton className="size-5 rounded" />
                  <Skeleton className="h-4 w-40" />
                </div>
              ))}
            </div>
          ))}
          <Skeleton className="h-12 w-28 rounded-full" />
        </SkeletonRegion>
      )}
    </section>
  );
}
