import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";

// The language is read once per page load, so these modules are loaded fresh with English saved on the "phone".
describe("English", () => {
  beforeAll(() => {
    vi.resetModules();
    vi.stubGlobal("localStorage", { getItem: (k: string) => (k === "waqti-lang" ? "en" : null), setItem: () => {} });
  });
  afterAll(() => {
    vi.unstubAllGlobals();
    vi.resetModules();
  });

  it("labels, plurals, errors and times are in English", async () => {
    const { formatDays, formatMinutes, formatDay, STATUS_LABEL } = await import("./requests");
    const { ERROR_TEXT } = await import("./errors");
    const { format12 } = await import("./time12");
    expect(formatDays(1)).toBe("1 day");
    expect(formatDays(12)).toBe("12 days");
    expect(formatMinutes(150)).toBe("2 hours 30 min");
    expect(STATUS_LABEL.pending).toBe("Pending");
    expect(ERROR_TEXT.forbidden).toBe("You are not allowed to do this.");
    expect(format12(13, 5)).toBe("1:05 PM");
    expect(formatDay("2026-11-03")).toBe("Tuesday 3 November");
  });

  it("the first paint is already left to right (theme-init.js reads the same key)", () => {
    const init = readFileSync(new URL("../../public/theme-init.js", import.meta.url), "utf8");
    expect(init).toContain('localStorage.getItem("waqti-lang") === "en"');
    expect(init).toContain('setAttribute("dir", "ltr")');
  });
});
