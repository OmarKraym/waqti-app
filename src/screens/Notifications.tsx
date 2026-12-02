import { useEffect, useRef, useState } from "react";
import { api } from "../lib/client";
import { AppError, ERROR_TEXT } from "../lib/errors";
import { keysOf, currentSubscription, readPushState, subscribe, unsubscribe, type PushState } from "../lib/push";
import { keepStorage, readNotificationPrefs, saveNotificationPrefs } from "../lib/localSettings";
import type { NotificationSettings } from "../lib/types";
import { holidayItems, loadCalendar, saveCalendar, type Calendar } from "../lib/calendar";
import { browserStorage, loadCachedState } from "../lib/offlineQueue";
import { dayKey } from "../lib/timecard";
import { AppBar, Banner, Icon, Switch, Button } from "../components";
import { tr } from "../lib/i18n";

type Note = { kind: "success" | "warning" | "error"; text: string } | null;

const BEFORE_IN = [0, 5, 10, 15, 30, 60];
const BEFORE_OUT = [0, 5, 10, 15, 30];

const minutesLabel = (m: number, at: string) => (m === 0 ? at : m === 60 ? tr("قبلها بساعة", "1 hour before") : tr(`قبلها بـ ${m} دقيقة`, `${m} minutes before`));

/** One reminder: green icon for check-in, red for check-out; title and switch on one line; the time picker below. */
function ReminderRow({ kind, id, title, selectLabel, on, value, options, atLabel, online, onToggle, onValue }: {
  kind: "in" | "out"; id: string; title: string; selectLabel: string;
  on: boolean; value: number; options: number[]; atLabel: string; online: boolean;
  onToggle: (next: boolean) => void; onValue: (minutes: number) => void;
}) {
  return (
    <div className={`rem-row${on ? "" : " is-off"}`}>
      <div className="switch-row">
        <span className={`rem-row__icon rem-row__icon--${kind}`} aria-hidden="true"><Icon name={kind === "in" ? "arrive" : "leave"} /></span>
        <span className="switch-row__label" id={`${id}-label`}>{title}</span>
        <Switch checked={on} labelledBy={`${id}-label`} disabled={!online} onChange={onToggle} />
      </div>
      <label className="rem-row__when">
        <span>{tr("متى يصلك التذكير؟", "When should it remind you?")}</span>
        <select aria-label={selectLabel} value={value} disabled={!online || !on} onChange={(e) => onValue(Number(e.target.value))}>
          {options.map((m) => <option key={m} value={m}>{minutesLabel(m, atLabel)}</option>)}
        </select>
      </label>
    </div>
  );
}

/** Official holidays still to come (cancelled ones too, until their date has passed). Saved on the phone. */
function HolidaysCard({ userId }: { userId: string }) {
  const [calendar, setCalendar] = useState<Calendar | null>(() => loadCalendar(userId));
  useEffect(() => {
    let alive = true;
    api.getCalendar().then((c) => { if (c && alive) { saveCalendar(userId, c); setCalendar(c); } }).catch(() => undefined);
    return () => { alive = false; };
  }, [userId]);
  const tz = loadCachedState(browserStorage(), userId)?.data.company.timezone ?? "Africa/Tripoli";
  const items = holidayItems(calendar, dayKey(Date.now(), tz));
  return (
    <section className="notif-card" aria-labelledby="holidays-title">
      <h2 id="holidays-title" className="section__title">{tr("العطل الرسمية", "Official holidays")}</h2>
      {items.length === 0 ? (
        <p className="u-muted">{tr("لا توجد عطل رسمية قادمة.", "No upcoming official holidays.")}</p>
      ) : (
        <ul className="holidays">
          {items.map((h) => (
            <li key={`${h.name}-${h.when}`} className={[h.cancelled ? "is-cancelled" : "", h.kind === "annual_leave" ? "holidays__item--leave" : ""].join(" ").trim() || undefined}>
              <span className="holidays__name">{h.name}{h.kind === "annual_leave" && <span className="holidays__tag">{tr("إجازة سنوية", "Annual leave")}</span>}</span>
              <span className="holidays__when" dir="auto">{h.when}</span>
              {h.note && <span className="holidays__note">{h.note}</span>}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

export function Notifications({ online, userId, onBack }: { online: boolean; userId: string; onBack?: () => void }) {
  const [push, setPush] = useState<PushState | null>(null);
  // The last saved choices are on this phone too: they show at once, survive an app update, and stay if the server is slow.
  // (`devices` is only known from the server; until it answers it is assumed fine so no false warning shows.)
  const [settings, setSettings] = useState<NotificationSettings | null>(() => {
    const kept = readNotificationPrefs(userId);
    return kept ? { ...kept, devices: 1 } : null;
  });
  const [loadError, setLoadError] = useState(false);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<Note>(null);
  const saveRun = useRef(0);

  async function refresh() {
    setPush(await readPushState());
    try {
      const fresh = await api.getNotificationSettings();
      setSettings(fresh);
      saveNotificationPrefs(userId, fresh);
      setLoadError(false);
    } catch (e) {
      if (e instanceof AppError && e.code === "not_authenticated") return void api.signOut();
      setLoadError(true);
    }
  }

  useEffect(() => {
    refresh();
    void keepStorage();
  }, []);

  const fail = (e: unknown) => {
    const code = e instanceof AppError ? e.code : "unknown";
    setNote({ kind: "error", text: code === "network" ? tr("لا يوجد اتصال بالخادم. حاول مرة أخرى.", "No connection to the server. Try again.") : ERROR_TEXT[code] });
  };

  async function turnOn() {
    if (busy) return;
    setBusy(true);
    setNote(null);
    try {
      const keys = await subscribe();
      await api.savePushSubscription(keys);
      setNote({ kind: "success", text: tr("تم تفعيل الإشعارات على هذا الجهاز.", "Notifications are on for this device.") });
    } catch (e) {
      const msg = e instanceof Error ? e.message : "";
      if (msg === "denied") setNote({ kind: "error", text: tr("رفضت الإذن بالإشعارات. يمكنك السماح بها لاحقًا من إعدادات المتصفح أو الهاتف.", "You declined notifications. You can allow them later in the browser or phone settings.") });
      else if (msg === "dismissed") setNote({ kind: "warning", text: tr("لم تُفعَّل الإشعارات. اضغط «تفعيل الإشعارات» ثم اختر «سماح».", "Notifications are not on. Tap “Turn on notifications”, then choose “Allow”.") });
      else if (e instanceof AppError) fail(e);
      else setNote({ kind: "error", text: tr("تعذّر تفعيل الإشعارات على هذا الجهاز.", "Could not turn on notifications on this device.") });
    } finally {
      setBusy(false);
      refresh();
    }
  }

  async function turnOff() {
    if (busy) return;
    setBusy(true);
    setNote(null);
    try {
      const endpoint = await unsubscribe();
      if (endpoint) await api.deletePushSubscription(endpoint);
      setNote({ kind: "success", text: tr("أُوقفت الإشعارات على هذا الجهاز.", "Notifications are off for this device.") });
    } catch (e) {
      fail(e);
    } finally {
      setBusy(false);
      refresh();
    }
  }

  async function test() {
    if (busy) return;
    setBusy(true);
    setNote(null);
    try {
      // Make sure the server knows this device (e.g. after signing in again on it).
      const sub = await currentSubscription();
      if (sub) await api.savePushSubscription(keysOf(sub));
      await api.testNotification();
      setNote({ kind: "success", text: tr("أُرسل إشعار تجريبي. يصل خلال ثوانٍ.", "A test notification was sent. It arrives within seconds.") });
    } catch (e) {
      fail(e);
    } finally {
      setBusy(false);
    }
  }

  async function save(next: NotificationSettings) {
    const prev = settings;
    setSettings(next); // shown at once; reverted if the server refuses
    const mine = ++saveRun.current;
    try {
      const saved = await api.setNotificationSettings(next);
      saveNotificationPrefs(userId, saved);
      if (mine === saveRun.current) setSettings(saved);
    } catch (e) {
      if (mine === saveRun.current) setSettings(prev);
      fail(e);
    }
  }

  return (
    <>
    <AppBar title={tr("التنبيهات", "Reminders")} sub={tr("تذكير الحضور والانصراف والعطل الرسمية", "Check-in and check-out reminders, and official holidays")} onBack={onBack} />
    <main className="container notif">
      {!online && <Banner kind="warning">{tr("الإعدادات تحتاج اتصالًا بالإنترنت.", "Settings need an internet connection.")}</Banner>}
      {note && <Banner kind={note.kind} onClose={() => setNote(null)}>{note.text}</Banner>}

      <HolidaysCard userId={userId} />

      <section className="notif-card" aria-labelledby="device-title">
        <h2 id="device-title" className="section__title">{tr("هذا الجهاز", "This device")}</h2>
        {push === null ? (
          <p className="u-muted">{tr("جارٍ التحقق…", "Checking…")}</p>
        ) : push === "on" ? (
          <>
            <p className="state-line state-line--on"><Icon name="check" />{tr("الإشعارات مفعّلة على هذا الجهاز.", "Notifications are on for this device.")}</p>
            <div className="actions">
              <Button onClick={test} disabled={busy || !online}>{tr("إرسال إشعار تجريبي", "Send a test notification")}</Button>
              <Button variant="danger-text" onClick={turnOff} disabled={busy || !online}>{tr("إيقاف على هذا الجهاز", "Turn off on this device")}</Button>
            </div>
          </>
        ) : push === "off" ? (
          <>
            <p className="state-line"><Icon name="bell" />{tr("فعّلها لتصلك الطلبات وتذكيرات الدوام حتى والتطبيق مغلق.", "Turn them on to get requests and shift reminders even when the app is closed.")}</p>
            <Button variant="primary" block onClick={turnOn} disabled={busy || !online} aria-busy={busy}>
              {busy ? tr("جارٍ التفعيل…", "Turning on…") : tr("تفعيل الإشعارات", "Turn on notifications")}
            </Button>
          </>
        ) : push === "ios_install" ? (
          <p>{tr("على iPhone تصل الإشعارات فقط من التطبيق المثبّت: اضغط زر المشاركة في Safari ثم «إضافة إلى الشاشة الرئيسية»، وافتح التطبيق من أيقونته ثم ارجع إلى هنا.", "On iPhone, notifications only come from the installed app: tap Share in Safari, then “Add to Home Screen”, open the app from its icon and come back here.")}</p>
        ) : push === "denied" ? (
          <p className="state-line alert-text"><Icon name="alert" />{tr("الإشعارات محظورة لهذا التطبيق. اسمح بها من إعدادات المتصفح أو الهاتف، ثم ارجع إلى هنا.", "Notifications are blocked for this app. Allow them in the browser or phone settings, then come back here.")}</p>
        ) : (
          <p>{tr("هذا المتصفح لا يدعم الإشعارات. جرّب متصفح Chrome، أو ثبّت التطبيق على الشاشة الرئيسية.", "This browser does not support notifications. Try Chrome, or install the app on your home screen.")}</p>
        )}
      </section>

      <section className="notif-card" aria-labelledby="req-n-title">
        <h2 id="req-n-title" className="section__title">{tr("الطلبات", "Requests")}</h2>
        <p className="notif-card__text">{tr("تصلك تلقائيًا: كل طلب ينتظر موافقتك عندما يصل دورك في مسار الموافقات، ونتيجة طلباتك (موافقة أو رفض).", "Sent automatically: every request that waits for your approval when your turn comes, and the result of your requests (approved or rejected).")}</p>
      </section>

      <section className="notif-card" aria-labelledby="rem-title">
        <h2 id="rem-title" className="section__title">{tr("تذكير الحضور والانصراف", "Check-in and check-out reminders")}</h2>
        {!settings ? (
          loadError ? (
            <div className="state-row"><span className="u-muted">{tr("تعذّر تحميل الإعدادات.", "Could not load the settings.")}</span><Button size="sm" onClick={refresh}>{tr("إعادة المحاولة", "Try again")}</Button></div>
          ) : (
            <p className="u-muted">{tr("جارٍ التحميل…", "Loading…")}</p>
          )
        ) : (
          <>
            <ReminderRow
              kind="in" id="rem-in" title={tr("تذكير بتسجيل الحضور", "Check-in reminder")} selectLabel={tr("وقت تذكير الحضور", "Check-in reminder time")}
              on={settings.remind_check_in} value={settings.check_in_before} options={BEFORE_IN} atLabel={tr("عند بداية الدوام", "At shift start")} online={online}
              onToggle={(v) => save({ ...settings, remind_check_in: v })}
              onValue={(m) => save({ ...settings, check_in_before: m })}
            />
            {settings.remind_check_in && (
              <p className="hint">{tr("وإن لم تسجّل حضورك بعد بداية الدوام بقليل، يصلك تذكير ثانٍ.", "If you have not checked in a little after your shift starts, you get a second reminder.")}</p>
            )}
            <ReminderRow
              kind="out" id="rem-out" title={tr("تذكير بتسجيل الانصراف", "Check-out reminder")} selectLabel={tr("وقت تذكير الانصراف", "Check-out reminder time")}
              on={settings.remind_check_out} value={settings.check_out_before} options={BEFORE_OUT} atLabel={tr("عند نهاية الدوام", "At shift end")} online={online}
              onToggle={(v) => save({ ...settings, remind_check_out: v })}
              onValue={(m) => save({ ...settings, check_out_before: m })}
            />
            {(settings.remind_check_in || settings.remind_check_out) && settings.devices === 0 && (
              <p className="hint alert-text">{tr("لن تصلك التذكيرات حتى تفعّل الإشعارات على جهاز واحد على الأقل.", "You will not get reminders until notifications are on for at least one device.")}</p>
            )}
          </>
        )}
      </section>
    </main>
    </>
  );
}
