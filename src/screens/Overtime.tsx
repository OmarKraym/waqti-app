import { useEffect, useRef, useState } from "react";
import { newRequestId } from "../lib/attendance";
import { api } from "../lib/client";
import { AppError, ERROR_TEXT, type AppErrorCode } from "../lib/errors";
import {
  actualLine,
  emptyOvertimeDraft,
  limitsLine,
  overtimeDay,
  overtimeHours,
  overtimeInput,
  overtimeSignature,
  PHASE_LABEL,
  shiftLine,
  sortOvertime,
  type OvertimeDraft,
} from "../lib/overtime";
import { addDays, formatDay, formatMinutes } from "../lib/requests";
import type { OvertimeItem, OvertimeOverview, OvertimePreview } from "../lib/types";
import { AppBar, Banner, Button, Chip, ConfirmDialog, EmptyState, Icon, TimeField } from "../components";
import { tr } from "../lib/i18n";

type Done = (text: string, kind: "success" | "error") => void;

const errText = (e: unknown) => {
  const code: AppErrorCode = e instanceof AppError ? e.code : "unknown";
  return code === "network" ? tr("لم يصل رد من الخادم. حاول مرة أخرى.", "No reply from the server. Try again.") : ERROR_TEXT[code];
};

// ---------------------------------------------------------------- assigned to me

export function MyOvertime({ data, online, onDone }: { data: OvertimeOverview; online: boolean; onDone: Done }) {
  const items = sortOvertime(data.mine).filter((o) => o.phase !== "cancelled" || Date.parse(o.start_at) > Date.now() - 7 * 86_400_000);
  if (items.length === 0) return null;
  return (
    <section aria-labelledby="ot-mine-title">
      <h2 id="ot-mine-title" className="section__title">{tr("العمل الإضافي المكلَّف به", "My overtime assignments")}</h2>
      <ul className="req-list">
        {items.map((o) => <li key={o.id}><MyOvertimeCard item={o} tz={data.timezone} online={online} onDone={onDone} /></li>)}
      </ul>
    </section>
  );
}

function MyOvertimeCard({ item, tz, online, onDone }: { item: OvertimeItem; tz: string; online: boolean; onDone: Done }) {
  const [writing, setWriting] = useState(false);
  const [note, setNote] = useState(item.employee_note ?? "");
  const [busy, setBusy] = useState(false);
  const open = item.phase === "upcoming" || item.phase === "now";
  const actual = actualLine(item);

  async function send() {
    if (busy || !note.trim()) return;
    setBusy(true);
    try {
      await api.noteOvertime(item.id, note.trim());
      setWriting(false);
      onDone(tr(`أُرسلت ملاحظتك إلى ${item.assigned_by.full_name}.`, `Your note was sent to ${item.assigned_by.full_name}.`), "success");
    } catch (e) {
      onDone(errText(e), "error");
    } finally {
      setBusy(false);
    }
  }

  return (
    <article className={`req-card req-card--overtime req-card--${item.phase}`}>
      <header className="req-card__head">
        <p className="req-card__title">{tr("عمل إضافي · ", "Overtime · ")}{formatMinutes(item.minutes)}</p>
        <Chip status={`ot-${item.phase}`}>{PHASE_LABEL[item.phase]}</Chip>
      </header>
      <p className="req-card__period">{formatDay(overtimeDay(item, tz))}{" · "}<span>{overtimeHours(item, tz)}</span></p>
      {item.task && <p className="req-card__reason">{tr("«", "“")}{item.task}{tr("»", "”")}</p>}
      <p className="req-card__progress">{tr("كلّفك: ", "Assigned by: ")}{item.assigned_by.full_name}{item.phase === "cancelled" && item.cancelled_by_name ? tr(` · ألغاه: ${item.cancelled_by_name}`, ` · cancelled by: ${item.cancelled_by_name}`) : ""}</p>
      {actual && <p className="req-card__meta">{actual}</p>}
      {item.employee_note && !writing && <p className="req-card__note">{tr("ملاحظتك: «", "Your note: “")}{item.employee_note}{tr("»", "”")}</p>}
      {open && (writing ? (
        <div className="req-card__reject">
          <label className="field">
            <span>{tr("ملاحظة لمن كلّفك (مثلًا: لا أستطيع الحضور ولماذا)", "A note for who assigned you (e.g. I cannot come, and why)")}</span>
            <textarea value={note} maxLength={500} rows={2} onChange={(e) => setNote(e.target.value)} />
          </label>
          <div className="actions">
            <Button onClick={() => setWriting(false)} disabled={busy}>{tr("تراجع", "Back")}</Button>
            <Button variant="primary" onClick={send} disabled={busy || !online || !note.trim()} aria-busy={busy}>{tr("إرسال الملاحظة", "Send note")}</Button>
          </div>
        </div>
      ) : (
        <Button variant="ghost" size="sm" className="req-card__cancel" onClick={() => setWriting(true)} disabled={!online}>
          {item.employee_note ? tr("تعديل الملاحظة", "Edit note") : tr("لا أستطيع / ملاحظة", "I can't / note")}
        </Button>
      ))}
    </article>
  );
}

// ---------------------------------------------------------------- what I assigned (managers)

export function TeamOvertime({ data, online, onDone, onAssign }: { data: OvertimeOverview; online: boolean; onDone: Done; onAssign: () => void }) {
  if (data.team.length === 0) return null;
  const items = sortOvertime(data.assigned_by_me);
  return (
    <section aria-labelledby="ot-team-title">
      <div className="section__head">
        <h2 id="ot-team-title" className="section__title">{tr("العمل الإضافي لفريقك", "Your team's overtime")}</h2>
        <Button size="sm" onClick={onAssign} disabled={!online}><Icon name="plus" />{tr("تكليف بعمل إضافي", "Assign overtime")}</Button>
      </div>
      {items.length === 0 ? (
        <EmptyState>{tr("لم تكلّف أحدًا بعد", "You have not assigned anyone yet")}</EmptyState>
      ) : (
        <ul className="req-list">
          {items.map((o) => <li key={o.id}><TeamOvertimeCard item={o} tz={data.timezone} online={online} onDone={onDone} /></li>)}
        </ul>
      )}
    </section>
  );
}

function TeamOvertimeCard({ item, tz, online, onDone }: { item: OvertimeItem; tz: string; online: boolean; onDone: Done }) {
  const [busy, setBusy] = useState(false);
  const [asking, setAsking] = useState(false);
  const actual = actualLine(item);
  async function cancel() {
    if (busy) return;
    setBusy(true);
    try {
      await api.cancelOvertime(item.id);
      onDone(tr("أُلغي التكليف.", "The assignment was cancelled."), "success");
    } catch (e) {
      onDone(errText(e), "error");
    } finally {
      setBusy(false);
      setAsking(false);
    }
  }
  return (
    <article className={`req-card req-card--overtime req-card--${item.phase}${item.employee_note && item.phase !== "cancelled" ? " has-note" : ""}`}>
      <header className="req-card__head">
        <div className="u-min-w-0">
          <p className="req-card__who u-truncate">{item.employee.full_name}</p>
          <p className="req-card__title">{tr("عمل إضافي · ", "Overtime · ")}{formatMinutes(item.minutes)}</p>
        </div>
        <Chip status={`ot-${item.phase}`}>{PHASE_LABEL[item.phase]}</Chip>
      </header>
      <p className="req-card__period">{formatDay(overtimeDay(item, tz))}{" · "}<span>{overtimeHours(item, tz)}</span></p>
      {item.task && <p className="req-card__reason">{tr("«", "“")}{item.task}{tr("»", "”")}</p>}
      {item.employee_note && <p className="req-card__note">{tr("ملاحظة الموظف: «", "Employee's note: “")}{item.employee_note}{tr("»", "”")}</p>}
      {actual && <p className="req-card__meta">{actual}</p>}
      {item.phase === "upcoming" && (
        <Button variant="ghost" size="sm" className="req-card__cancel" onClick={() => setAsking(true)} disabled={busy || !online}>{tr("إلغاء التكليف", "Cancel assignment")}</Button>
      )}
      {asking && (
        <ConfirmDialog title={tr("إلغاء التكليف", "Cancel assignment")} confirmLabel={tr("إلغاء التكليف", "Cancel assignment")} danger busy={busy}
          onConfirm={() => void cancel()} onCancel={() => setAsking(false)}>
          {tr("إلغاء تكليف ", "Cancel the assignment of ")}{item.employee.full_name}{tr("؟ سيصله إشعار بالإلغاء.", "? They will be notified.")}
        </ConfirmDialog>
      )}
    </article>
  );
}

// ---------------------------------------------------------------- the assignment form

const PREVIEW_DELAY_MS = 400;

export function AssignOvertimeForm({ data, online, onClose, onSent }: {
  data: OvertimeOverview; online: boolean; onClose: () => void; onSent: (o: OvertimeItem) => void;
}) {
  const tz = data.timezone;
  const [draft, setDraft] = useState<OvertimeDraft>(() => emptyOvertimeDraft(data.today, data.team.length === 1 ? data.team[0].id : ""));
  const [preview, setPreview] = useState<{ sig: string; result: OvertimePreview } | null>(null);
  const [previewError, setPreviewError] = useState<{ sig: string; text: string } | null>(null);
  const [sending, setSending] = useState(false);
  const [sendError, setSendError] = useState<string | null>(null);
  const key = useRef<{ sig: string; key: string } | null>(null);

  const built = overtimeInput(draft, tz);
  const sig = built.ok ? overtimeSignature(built.input) : null;

  useEffect(() => {
    if (!built.ok || !online) return;
    const input = built.input;
    const s = overtimeSignature(input);
    let alive = true;
    const t = setTimeout(async () => {
      try {
        const result = await api.previewOvertime(input);
        if (alive) { setPreview({ sig: s, result }); setPreviewError(null); }
      } catch (e) {
        if (alive) setPreviewError({ sig: s, text: errText(e) });
      }
    }, PREVIEW_DELAY_MS);
    return () => { alive = false; clearTimeout(t); };
    // eslint-disable-next-line react-hooks/exhaustive-deps -- the signature is the content
  }, [sig, online]);

  const set = (patch: Partial<OvertimeDraft>) => { setSendError(null); setDraft((d) => ({ ...d, ...patch })); };
  const current = preview && preview.sig === sig ? preview.result : null;
  const problem = !built.ok ? (built.error ? ERROR_TEXT[built.error] : null) : previewError && previewError.sig === sig ? previewError.text : null;
  const canSend = built.ok && current !== null && problem === null && !sending && online;

  async function send() {
    if (!built.ok || !canSend) return;
    if (!key.current || key.current.sig !== sig) key.current = { sig: sig!, key: newRequestId() };
    setSending(true);
    setSendError(null);
    try {
      onSent(await api.assignOvertime(key.current.key, built.input));
    } catch (e) {
      setSendError(e instanceof AppError && e.code === "network"
        ? tr("لم يصل رد من الخادم. اضغط «تكليف» مرة أخرى — لن يُكرَّر التكليف.", "No reply from the server. Tap “Assign” again — it will not be assigned twice.")
        : errText(e));
    } finally {
      setSending(false);
    }
  }

  const direct = data.team.filter((t) => t.direct);
  const below = data.team.filter((t) => !t.direct);

  return (
    <>
    <AppBar title={tr("تكليف بعمل إضافي", "Assign overtime")} onBack={onClose} backDisabled={sending} />
    <main className="container requests">
      <div className="form card">
        <label className="field">
          <span>{tr("الموظف", "Employee")}</span>
          <select value={draft.employee_id} onChange={(e) => set({ employee_id: e.target.value })}>
            <option value="">{tr("اختر الموظف…", "Choose the employee…")}</option>
            {direct.length > 0 && (
              <optgroup label={tr("يتبعونك مباشرة", "Report to you directly")}>
                {direct.map((t) => <option key={t.id} value={t.id}>{t.full_name}</option>)}
              </optgroup>
            )}
            {below.length > 0 && (
              <optgroup label={tr("ضمن فريقك", "In your team")}>
                {below.map((t) => <option key={t.id} value={t.id}>{t.full_name}{t.department ? ` — ${t.department}` : ""}</option>)}
              </optgroup>
            )}
          </select>
        </label>
        <label className="field">
          <span>{tr("اليوم", "Day")}</span>
          <input type="date" value={draft.date} min={data.today} max={addDays(data.today, 60)} onChange={(e) => set({ date: e.target.value })} />
        </label>
        <div className="stack">
          <TimeField label={tr("من الساعة", "From")} value={draft.from} step={5} onChange={(v) => set({ from: v })} />
          <TimeField label={tr("إلى الساعة", "To")} value={draft.to} step={5} onChange={(v) => set({ to: v })} />
        </div>
        <label className="field">
          <span>{tr("المهمة (اختياري، يراها الموظف)", "Task (optional, the employee sees it)")}</span>
          <textarea value={draft.task} maxLength={500} rows={2} onChange={(e) => set({ task: e.target.value })} placeholder={tr("مثال: جرد المخزن الرئيسي", "e.g. main warehouse stock count")} />
        </label>
      </div>

      {problem ? (
        <p className="preview preview--bad" role="alert">{problem}</p>
      ) : built.ok && online && !current ? (
        <p className="preview preview--muted" aria-live="polite">{tr("جارٍ التحقق…", "Checking…")}</p>
      ) : current ? (
        <div className="preview preview--ok" aria-live="polite">
          <p><strong>{formatMinutes(current.minutes)}</strong> · {shiftLine(current, tz)}</p>
          <p className="u-small">{limitsLine(current)}</p>
        </div>
      ) : null}

      {sendError && <Banner kind="error">{sendError}</Banner>}
      {!online && <Banner kind="warning">{tr("لا يوجد اتصال بالإنترنت.", "No internet connection.")}</Banner>}

      <Button variant="primary" block send onClick={send} disabled={!canSend} aria-busy={sending}>
        {sending ? tr("جارٍ الإرسال…", "Sending…") : tr("تكليف", "Assign")}
      </Button>
    </main>
    </>
  );
}
