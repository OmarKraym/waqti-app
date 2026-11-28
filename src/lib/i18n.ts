// Arabic / English. The language lives on the phone (like the theme) and is fixed for one page load: switching saves
// the choice and reloads, so every label, including the ones built once at module load, is in the new language.
// public/theme-init.js sets <html lang dir> from the same key before the first paint. Texts the server sends (company,
// holiday and leave-type names, push notifications) stay as the company wrote them.

export type Lang = "ar" | "en";

export const LANG_KEY = "waqti-lang";

/** Anything unknown (empty, old value, tampered) means Arabic. */
export function parseLang(raw: unknown): Lang {
  return raw === "en" ? "en" : "ar";
}

export function readLang(storage: Pick<Storage, "getItem"> | null): Lang {
  try {
    return parseLang(storage?.getItem(LANG_KEY));
  } catch {
    return "ar";
  }
}

export const dirFor = (l: Lang): "rtl" | "ltr" => (l === "ar" ? "rtl" : "ltr");
/** Dates are written in this locale (Latin digits either way: numberingSystem "latn" where it matters). */
export const localeFor = (l: Lang): string => (l === "ar" ? "ar-LY" : "en-GB");
export const trFor = (l: Lang) => (ar: string, en: string): string => (l === "ar" ? ar : en);

function storage(): Storage | null {
  try {
    return globalThis.localStorage ?? null;
  } catch {
    return null;
  }
}

/** This page load's language. */
export const LANG: Lang = readLang(storage());
/** The text in this page load's language: tr("نعم", "Yes"). */
export const tr = trFor(LANG);
export const LOCALE = localeFor(LANG);
export const isEn = LANG === "en";

/** Saves the choice and reloads the page in it. */
export function setLang(l: Lang): void {
  try {
    storage()?.setItem(LANG_KEY, l);
  } catch {
    return; // storage blocked: nothing to remember, stay as we are
  }
  globalThis.location?.reload();
}
