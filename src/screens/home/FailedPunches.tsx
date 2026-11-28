import { formatDate, formatTime } from "../../lib/attendance";
import { ERROR_TEXT } from "../../lib/errors";
import type { QueuedPunch } from "../../lib/offlineQueue";
import { Button, Icon } from "../../components";
import { tr } from "../../lib/i18n";

/** Punches saved on the phone that the server refused: listed for the company to correct, then dismissed. */
export function FailedPunches({ failed, timeZone, onDismiss }: { failed: QueuedPunch[]; timeZone: string; onDismiss: () => void }) {
  if (failed.length === 0) return null;
  return (
    <section className="failed" role="alert">
      <h3 className="section__title"><Icon name="alert" className="icon--inline" />{tr("تسجيلات لم يقبلها الخادم", "Punches the server did not accept")}</h3>
      <ul className="failed__list">
        {failed.map((q) => (
          <li key={q.request_id} className="failed__item">
            <span className="failed__what">
              {q.action === "check_in" ? tr("حضور", "Check-in") : tr("انصراف", "Check-out")} {formatDate(q.offline_at, timeZone)}{" "}
              <span dir="ltr">{formatTime(q.offline_at, timeZone)}</span>
            </span>
            <span className="failed__reason">{ERROR_TEXT[q.error_code ?? "unknown"]}</span>
          </li>
        ))}
      </ul>
      <p className="hint">{tr("هذه التسجيلات لم تُحسب. تواصل مع إدارة شركتك لتصحيحها.", "These punches were not counted. Contact your company's administration to correct them.")}</p>
      <Button variant="ghost" block onClick={onDismiss}>{tr("فهمت، إخفاء", "Got it, hide")}</Button>
    </section>
  );
}
