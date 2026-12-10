// Comparing Smile versions ("0.0.21", "0.0.21+22") for the minimum-version
// gate (migrations/0119, 2026-12-10). Only the dotted numbers count.
export function versionParts(v: string): number[] {
  return v.split("+")[0].split(".").map((x) => parseInt(x, 10) || 0);
}

/** True when [version] is known and older than [minimum]; unknown is never "too old". */
export function isOlderThan(version: string | null | undefined, minimum: string | null | undefined): boolean {
  if (!version || !minimum) return false;
  const a = versionParts(version), b = versionParts(minimum);
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    const d = (a[i] ?? 0) - (b[i] ?? 0);
    if (d !== 0) return d < 0;
  }
  return false;
}
