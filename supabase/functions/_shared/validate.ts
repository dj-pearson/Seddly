import { invalid } from "./http.ts";

export const COMMITMENT_STATUSES = ["pending", "fulfilled", "overdue", "disputed", "dismissed"];
export const COMMITMENT_SOURCES = ["auto", "share_sheet", "manual"];
export const COMMITMENT_CATEGORIES = [
  "housing",
  "freelance",
  "purchases",
  "personal",
  "medical",
  "insurance",
  "uncategorized",
];

/** `yyyy-MM-dd`, or a full ISO 8601 timestamp with a time zone. Impossible dates fail. */
export function isIsoDate(value: string): boolean {
  const match = /^(\d{4}-\d{2}-\d{2})(T\d{2}:\d{2}(:\d{2}(\.\d{1,9})?)?(Z|[+-]\d{2}:?\d{2}))?$/.exec(value);
  if (!match) return false;
  const day = new Date(`${match[1]}T00:00:00Z`);
  if (Number.isNaN(day.getTime()) || day.toISOString().slice(0, 10) !== match[1]) return false;
  return !match[2] || !Number.isNaN(Date.parse(value));
}

/** Collects every problem in one input, so callers can fix them in one go. */
export class Checker {
  readonly errors: Record<string, string> = {};

  text(field: string, value: unknown, max: number): string {
    if (typeof value !== "string" || !value.trim()) this.errors[field] = "must be a non-empty string";
    else if (value.length > max) this.errors[field] = `must not exceed ${max} characters`;
    else return value;
    return "";
  }

  optionalText(field: string, value: unknown, max: number): string | null {
    return value === undefined || value === null || value === "" ? null : this.text(field, value, max);
  }

  oneOf(field: string, value: unknown, allowed: string[]): string {
    if (typeof value === "string" && allowed.includes(value)) return value;
    this.errors[field] = `must be one of ${allowed.join(", ")}`;
    return "";
  }

  date(field: string, value: unknown): string {
    if (typeof value === "string" && isIsoDate(value)) return value;
    this.errors[field] = "must be an ISO 8601 date";
    return "";
  }

  optionalDate(field: string, value: unknown): string | null {
    return value === undefined || value === null ? null : this.date(field, value);
  }

  /** Non-negative, and within DECIMAL(10,2). */
  optionalAmount(field: string, value: unknown): number | null {
    if (value === undefined || value === null) return null;
    if (typeof value === "number" && value >= 0 && value < 1e8) return value;
    this.errors[field] = "must be a number from 0 to 99999999.99";
    return null;
  }

  integer(field: string, value: unknown, min: number, max: number): number {
    if (typeof value === "number" && Number.isInteger(value) && value >= min && value <= max) return value;
    this.errors[field] = `must be a whole number from ${min} to ${max}`;
    return min;
  }

  done(): void {
    if (Object.keys(this.errors).length > 0) throw invalid(this.errors);
  }
}
