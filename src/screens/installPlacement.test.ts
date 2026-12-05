import { readdirSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

// Omar's decisions: the "install the app" line is on the login screen (2026-11-08), and the profile page keeps an install card
// until the app is really installed (2026-12-05). No other screen offers it.
const screensDir = new URL("./", import.meta.url);
const read = (rel: string) => readFileSync(new URL(rel, import.meta.url), "utf8");
const screenFiles = readdirSync(screensDir).filter((f) => /\.tsx?$/.test(f) && !f.endsWith(".test.ts"));
const USES_INSTALL_UI = /\b(InstallLine|InstallCard|useInstall|useProfileInstall|installStore|installView|profileInstallView|installState|createInstallStore|startInstallCapture)\b/;
const ALLOWED = ["Login.tsx", "Profile.tsx"]; // InstallLine / InstallCard live in components/, the hooks in hooks/

describe("where the install line lives", () => {
  it("no other screen inside the app uses it (Home, Main, Requests, ...)", () => {
    const inside = screenFiles.filter((f) => !ALLOWED.includes(f));
    expect(inside.length).toBeGreaterThan(5);   // the scan really reads the screens
    expect(inside.filter((f) => USES_INSTALL_UI.test(read(f)))).toEqual([]);
    expect(read("../App.tsx")).not.toMatch(USES_INSTALL_UI);
  });

  it("the old button at the foot of Home is gone too", () => {
    expect(read("./Home.tsx")).not.toContain("تثبيت التطبيق");
    expect(read("./Home.tsx")).not.toMatch(/beforeinstallprompt|appinstalled/);
  });

  it("the login screen shows it", () => {
    expect(read("./Login.tsx")).toMatch(/<InstallLine\b/);
    expect(read("./Login.tsx")).toMatch(/useInstall\(\)/);
  });

  it("the profile page shows the install card, with no close button (it stays until installed)", () => {
    expect(read("./Profile.tsx")).toMatch(/<InstallCard\b/);
    expect(read("./Profile.tsx")).toMatch(/useProfileInstall\(\)/);
    const card = read("../components/InstallCard.tsx");
    expect(card).not.toMatch(/onClose|aria-label=\{tr\("إغلاق"/);
    for (const b of card.match(/<button\b[^>]*>/g) ?? []) expect(b).toContain('type="button"');
  });

  it("the browser's prompt is caught at start-up, before any screen (it comes once, early)", () => {
    const main = read("../main.tsx");
    // a real call on its own line: a commented-out call must not pass
    const call = main.match(/^startInstallCapture\(\);/m);
    expect(call).not.toBeNull();
    expect(call!.index!).toBeLessThan(main.indexOf("createRoot("));
  });

  it("no button of the line can submit the login form it sits in", () => {
    const src = read("../components/InstallLine.tsx");
    const buttons = src.match(/<button\b[^>]*>/g) ?? [];
    expect(buttons.length).toBe(3);
    for (const b of buttons) expect(b).toContain('type="button"');
  });
});
