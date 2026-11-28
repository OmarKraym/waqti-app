import { formatTime } from "../../lib/attendance";
import { statusHeadline } from "../../lib/statusHeadline";
import { clockDuration, todayEnds, workedToday, type CardRow } from "../../lib/timecard";
import type { AttendanceState, LocationStatus } from "../../lib/types";
import { Icon } from "../../components";
import { useServerNow } from "./ServerClock";
import { tr } from "../../lib/i18n";

const STATUS_TEXT: Partial<Record<LocationStatus, string>> = {
  outside: tr("خارج النطاق", "Outside area"),
  unavailable: tr("بدون موقع", "No location"),
  inaccurate: tr("دقة ضعيفة", "Poor accuracy"),
};

/** A check-out with no check-in before it (the employee forgot to check in). */
function noCheckIn(rows: CardRow[], i: number): boolean {
  return rows[i].action === "check_out" && rows[i].kind === "stamped" && (i === 0 || rows[i - 1].action === "check_out");
}

/** The colour of the status badge: green while he is at work, amber while something waits, grey otherwise. */
function tone(data: AttendanceState, rows: CardRow[]): "success" | "warning" | "neutral" {
  const last = [...rows].reverse().find((r) => r.kind !== "empty");
  if (last?.kind === "pencil") return "warning";
  if (data.open_session) return "success";
  return "neutral";
}

/** One of the three cells: label over a time. A punch still on the phone is grey and dashed; the newest one flashes. */
function Cell({ label, kind, row, timeZone, freshId }: { label: string; kind: "in" | "out"; row?: CardRow; timeZone: string; freshId: string | null }) {
  return (
    <div className={`today__cell today__cell--${kind}`}>
      <span className="today__label">{label}</span>
      {row?.time ? (
        <span className={`today__time${row.kind === "pencil" ? " is-pencil" : ""}${row.key === freshId ? " is-fresh" : ""}`} dir="ltr">
          {formatTime(row.time, timeZone)}
        </span>
      ) : (
        <span className="today__time is-empty" dir="ltr" aria-label={tr("لم يُسجَّل بعد", "Not recorded yet")}>--:--</span>
      )}
    </div>
  );
}

/** Today's attendance card: status, check-in, check-out, hours; every punch listed when there is more to say. */
export function Timecard({ data, rows, offsetMs, freshId }: { data: AttendanceState; rows: CardRow[]; offsetMs: number; freshId: string | null }) {
  const tz = data.company.timezone;
  const now = useServerNow(offsetMs);
  const { firstIn, lastOut } = todayEnds(rows);
  const worked = workedToday(rows, data.open_session?.started_at ?? null, now);
  const filled = rows.filter((r) => r.kind !== "empty");
  const detail = filled.length > 2 || filled.some((r) => r.kind === "pencil" || r.byAdmin || r.needsReview);
  return (
    <section className="card today" aria-label={tr("حضور اليوم", "Today's attendance")}>
      <header className="today__head">
        <h2 className="card__title">{tr("حضور اليوم", "Today's attendance")}</h2>
        <span className={`badge-status badge-status--${tone(data, rows)}`} role="status" aria-live="polite">
          <span className="badge-status__dot" aria-hidden="true" />
          {statusHeadline(data, rows, now, tz)}
        </span>
      </header>
      <div className="today__cells">
        <Cell label={tr("وقت الحضور", "Check-in")} kind="in" row={firstIn} timeZone={tz} freshId={freshId} />
        <Cell label={tr("وقت الانصراف", "Check-out")} kind="out" row={lastOut} timeZone={tz} freshId={freshId} />
        <div className="today__cell">
          <span className="today__label">{tr("إجمالي الساعات", "Total hours")}</span>
          <span className={`today__time${worked > 0 ? "" : " is-empty"}`} dir="ltr">{clockDuration(worked)}</span>
        </div>
      </div>
      {detail && (
        <ol className="today__list" aria-label={tr("حركات اليوم", "Today's punches")}>
          {rows.map((r, i) => r.kind === "empty" ? null : (
            <li key={r.key} className="today__item">
              <span className={`today__kind today__kind--${r.action === "check_in" ? "in" : "out"}`}>
                <Icon name={r.action === "check_in" ? "arrive" : "leave"} />
                {r.action === "check_in" ? tr("حضور", "Check-in") : tr("انصراف", "Check-out")}
              </span>
              <span className={`today__item-time today__item-time--${r.action === "check_in" ? "in" : "out"}`} dir="ltr">{formatTime(r.time!, tz)}</span>
              {r.kind === "pencil" && <span className="note-chip"><Icon name="phone" />{tr("لم يُرسل بعد", "Not sent yet")}</span>}
              {r.kind === "stamped" && r.byAdmin && <span className="note-chip">{tr("أضافه المدير", "Added by manager")}</span>}
              {r.kind === "stamped" && r.needsReview && (
                <span className="note-chip note-chip--warning"><Icon name="alert" />{noCheckIn(rows, i) ? tr("بدون حضور مسجّل", "No check-in recorded") : STATUS_TEXT[r.event!.location_status] ?? tr("للمراجعة", "To review")}</span>
              )}
            </li>
          ))}
        </ol>
      )}
      {data.leave_today && filled.length === 0 && (
        <p className="today__note">{tr("لا يُطلب منك البصم اليوم. وإن سجّلت حضورك يُلغى هذا اليوم من إجازتك.", "You do not need to punch today. If you check in, this day is removed from your leave.")}</p>
      )}
    </section>
  );
}
