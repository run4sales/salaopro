export type NavigationPeriod = "7" | "15" | "30" | "month" | "month-to-date" | "custom";

/** Resolve relative selections on the viewing day, never from cached endpoints. */
export function resolveNavigationPeriod(period: NavigationPeriod, customStart: Date, customEnd: Date, now = new Date()) {
  if (period === "custom") return { start: customStart, end: customEnd };
  const start = new Date(now);
  const end = new Date(now);
  if (period === "month" || period === "month-to-date") {
    start.setDate(1);
    if (period === "month") end.setMonth(end.getMonth() + 1, 0);
  } else {
    start.setDate(start.getDate() - (Number(period) - 1));
  }
  start.setHours(0, 0, 0, 0);
  end.setHours(23, 59, 59, 999);
  return { start, end };
}