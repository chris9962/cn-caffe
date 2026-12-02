const kilometreFormatter = new Intl.NumberFormat("vi-VN", { maximumFractionDigits: 1 });

// Raw metres like "1143504 m" are unreadable once a staff member is far from the branch.
export function formatDistance(metres: number): string {
  if (metres < 1000) return `${Math.round(metres)} m`;
  return `${kilometreFormatter.format(metres / 1000)} km`;
}
