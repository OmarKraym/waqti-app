import { describe, expect, it } from "vitest";
import { LANG_KEY, dirFor, localeFor, parseLang, readLang, trFor } from "./i18n";

const store = (v: string | null) => ({ getItem: (k: string) => (k === LANG_KEY ? v : null) });

describe("i18n", () => {
  it("Arabic is the default for anything unknown", () => {
    expect(parseLang(null)).toBe("ar");
    expect(parseLang("fr")).toBe("ar");
    expect(parseLang("en")).toBe("en");
  });

  it("reads the saved language, and survives blocked storage", () => {
    expect(readLang(store("en"))).toBe("en");
    expect(readLang(store(null))).toBe("ar");
    expect(readLang(null)).toBe("ar");
    expect(readLang({ getItem: () => { throw new Error("blocked"); } })).toBe("ar");
  });

  it("picks the text, the direction and the date locale of the language", () => {
    expect(trFor("ar")("نعم", "Yes")).toBe("نعم");
    expect(trFor("en")("نعم", "Yes")).toBe("Yes");
    expect(dirFor("ar")).toBe("rtl");
    expect(dirFor("en")).toBe("ltr");
    expect(localeFor("ar")).toBe("ar-LY");
    expect(localeFor("en")).toBe("en-GB");
  });
});
