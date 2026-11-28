import { formatTime } from "./attendance";
import { dayKey, type CardRow } from "./timecard";
import type { AttendanceState } from "./types";
import { tr } from "./i18n";

/** The one line under the clock on the Home screen: what the server and today's card say about him right now. */
export function statusHeadline(data: AttendanceState, rows: CardRow[], nowMs: number, tz: string): string {
  // Nothing counts until the server stamps it: a pencil entry never reads as done.
  const last = [...rows].reverse().find((r) => r.kind !== "empty");
  if (last?.kind === "pencil") {
    return last.action === "check_in" ? tr("حضورك لم يُرسل بعد", "Your check-in is not sent yet") : tr("انصرافك لم يُرسل بعد", "Your check-out is not sent yet");
  }
  if (data.open_session) {
    const start = data.open_session.started_at;
    const sameDay = dayKey(start, tz) === dayKey(nowMs, tz);
    return tr(`أنت حاضر منذ ${sameDay ? "" : tr("أمس ", "yesterday ")}${formatTime(start, tz)}`, `At work since ${sameDay ? "" : tr("أمس ", "yesterday ")}${formatTime(start, tz)}`);
  }
  // What he did today decides, by the latest stamped movement. A check-in with no check-out and no open session is a session the server
  // closed (the shift window ended): he did check in, so never say he did not.
  if (last?.time) {
    return last.action === "check_out"
      ? tr(`سجّلت انصرافك الساعة ${formatTime(last.time, tz)}`, `Checked out at ${formatTime(last.time, tz)}`)
      : tr(`حضرت الساعة ${formatTime(last.time, tz)} ولم تسجّل الانصراف`, `Checked in at ${formatTime(last.time, tz)}, no check-out`);
  }
  // Nothing punched today: an approved leave covers today (phase 22), so nothing is asked of him.
  if (data.leave_today) return tr("أنت في إجازة معتمدة اليوم", "On approved leave today");
  return tr("لم تسجّل حضورك اليوم", "Not checked in today");
}
