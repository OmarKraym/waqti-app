// Annual leave balance texts (phase 18a: earned day by day, carried over, HR may change the days taken).
import { formatDays } from "./requests";
import type { CustomKind, LeaveBalance, RequestItem, RequestPreview } from "./types";
import { tr, LOCALE } from "./i18n";

export interface AnnualCard {
  value: number;
  sub: string;
  stats: { label: string; value: string }[];
}

/** The big annual card: what can be taken now, and the year. Older servers (no `earned`) keep the old wording. */
export function annualCard(b: LeaveBalance): AnnualCard {
  const entitled = b.entitled ?? 0;
  const value = b.remaining ?? 0;
  const carried = b.carried ?? 0;
  const third = carried > 0
    ? { label: tr("مرحّلة من السنة الماضية", "Carried from last year"), value: formatDays(carried) }
    : { label: b.earned === undefined ? tr("الرصيد الكلي", "Total balance") : tr("رصيد السنة", "Year's balance"), value: formatDays(entitled) };
  return {
    value,
    sub: b.earned === undefined ? tr(`متبقٍ من ${formatDays(entitled)}`, `left of ${formatDays(entitled)}`) : tr(`متاح حتى اليوم · ${formatDays(entitled)} للسنة كاملة`, `Available today · ${formatDays(entitled)} for the whole year`),
    stats: [
      { label: tr("مستخدمة", "Used"), value: formatDays(b.used) },
      { label: tr("قيد الموافقة", "Pending"), value: formatDays(b.pending) },
      third,
    ],
  };
}

/** Under the form when a leave is more than the balance: allowed with a reason. */
export function overBalanceLine(p: Pick<RequestPreview, "days" | "balance" | "over_balance"> | null): string | null {
  if (!p || !p.over_balance || p.days === null) return null;
  const left = Math.max(0, p.balance?.remaining ?? 0);
  return tr(`طلبك (${formatDays(p.days)}) أكثر من رصيدك المتاح (${formatDays(left)}). اكتب السبب، والإدارة تقرر.`, `Your request (${formatDays(p.days)}) is more than your available balance (${formatDays(left)}). Write the reason; the administration decides.`);
}

/** On a request: the days HR took from the balance, when different from the days asked. */
export function chargedLine(r: Pick<RequestItem, "type" | "days"> & { charged_days?: number | null }): string | null {
  if (r.type !== "leave" || r.charged_days === null || r.charged_days === undefined) return null;
  return tr(`خُصم من الرصيد: ${r.charged_days === 0 ? tr("لا شيء", "nothing") : formatDays(r.charged_days)}`, `Taken from the balance: ${r.charged_days === 0 ? tr("لا شيء", "nothing") : formatDays(r.charged_days)}`);
}

/** Under the leave type list, for a kind the administration added: what is left of its days this year (null = nothing to say). */
export function kindBalanceLine(b: LeaveBalance | null): string | null {
  if (!b) return null;
  if (b.entitled === null) return tr("أيام هذا النوع غير محدودة.", "This type has no day limit.");
  if (b.entitled === 0) return tr("لا أيام مخصصة لك من هذا النوع هذه السنة.", "You have no days of this type this year.");
  const left = Math.max(0, b.remaining ?? 0);
  return tr(`المتبقي لك: ${left === 0 ? tr("لا شيء", "nothing") : formatDays(left)} من ${formatDays(b.entitled)} هذه السنة.`, `You have ${left === 0 ? tr("لا شيء", "nothing") : formatDays(left)} left of ${formatDays(b.entitled)} this year.`);
}

/** With the other types of the year («حج: 4 أيام هذه السنة»): the kinds the administration added that were used or are waiting. */
export function customUsedTexts(kinds: CustomKind[]): string[] {
  return kinds
    .filter((k) => k.family === "leave" && k.balance && k.balance.used + k.balance.pending > 0)
    .map((k) => tr(`${k.name}: ${formatDays(k.balance!.used + k.balance!.pending)} هذه السنة`, `\u2068${k.name}\u2069: ${formatDays(k.balance!.used + k.balance!.pending)} this year`));
}

export interface AnnualExplain {
  /** One sentence: the year is earned day by day. */
  lead: string;
  /** The sum, line by line: what was earned (+), carried (+), taken (−), and what is left (total). */
  rows: { label: string; value: string; sign: "plus" | "minus" | "total" }[];
  /** What is still to come this year; null when the whole year is earned. */
  note: string | null;
}

const num = (n: number) => String(Math.round(n * 10) / 10);

/**
 * Why the annual balance is what it is, for the dialog that opens when the number is tapped. The same sum as the server
 * (phase 18a): earned up to as_of (+ carried) − used − used outside the app − waiting = remaining. Null on an older server.
 */
export function annualExplain(b: LeaveBalance): AnnualExplain | null {
  if (b.earned === undefined || b.entitled === null || b.remaining === null) return null;
  const carried = b.carried ?? 0;
  const outside = b.used_outside ?? 0;
  const yearDays = b.entitled - carried;
  const earnedYear = b.earned - carried;
  const when = b.as_of
    ? new Intl.DateTimeFormat(LOCALE, { day: "numeric", month: "long", timeZone: "UTC", numberingSystem: "latn" }).format(new Date(`${b.as_of}T12:00:00Z`))
    : tr("اليوم", "today");
  const rows: AnnualExplain["rows"] = [{ label: tr(`ما اكتسبته حتى ${when}`, `Earned up to ${when}`), value: formatDays(earnedYear), sign: "plus" }];
  if (carried > 0) rows.push({ label: tr("مرحّلة من السنة الماضية", "Carried from last year"), value: formatDays(carried), sign: "plus" });
  if (b.used > 0) rows.push({ label: tr("مستخدمة", "Used"), value: formatDays(b.used), sign: "minus" });
  if (outside > 0) rows.push({ label: tr("سجّلتها الإدارة خارج التطبيق", "Recorded by the administration outside the app"), value: formatDays(outside), sign: "minus" });
  if (b.pending > 0) rows.push({ label: tr("قيد الموافقة", "Pending"), value: formatDays(b.pending), sign: "minus" });
  rows.push({ label: tr("المتاح لك الآن", "Available now"), value: formatDays(b.remaining), sign: "total" });
  const rest = b.entitled - b.earned;
  return {
    lead: tr(`رصيدك السنوي ${formatDays(yearDays)} لا يُعطى دفعة واحدة، بل يُكتسب يومًا بيوم على مدار السنة (نحو ${num(yearDays / 12)} يوم كل شهر).`, `Your yearly balance of ${formatDays(yearDays)} is not given all at once: it is earned day by day through the year (about ${num(yearDays / 12)} days a month).`),
    rows,
    note: rest > 0 ? tr(`الباقي (${formatDays(rest)}) يُضاف تدريجيًا حتى نهاية السنة.`, `The rest (${formatDays(rest)}) is added gradually until the end of the year.`) : null,
  };
}
