import { useCallback, useEffect, useState } from "react";
import type { SessionUser } from "../lib/api";
import { registerDevice, supportsPlatformAuthenticator, type BiometricState } from "../lib/biometric";
import { api } from "../lib/client";
import { AppError, ERROR_TEXT } from "../lib/errors";
import { geoGrantedBefore, readLocation } from "../lib/location";
import { BIO_HELP, bioReason, chromeTabUrl, deviceInfo, diagLine, geoHelp, geoPermission, markSetupSeen, type BioEnv, type GeoContext } from "../lib/permissions";
import { readPushState, subscribe, type PushState } from "../lib/push";
import type { LocationPolicy } from "../lib/types";
import { Banner, Icon, type IconName, Button } from "../components";
import { tr } from "../lib/i18n";

type Status = "done" | "todo" | "blocked" | "busy";

function Step({ icon, title, status, children }: { icon: IconName; title: string; status: Status; children?: React.ReactNode }) {
  const label = status === "done" ? tr("تم", "Done") : status === "blocked" ? tr("يحتاج إجراء", "Needs action") : status === "busy" ? "…" : tr("مطلوب", "Required");
  return (
    <li className={`setup__step setup__step--${status}`}>
      <div className="setup__head">
        <span className="setup__icon" aria-hidden="true"><Icon name={status === "done" ? "check" : icon} /></span>
        <span className="setup__title">{title}</span>
        <span className={`setup__chip setup__chip--${status}`}>{label}</span>
      </div>
      {children && <div className="setup__body">{children}</div>}
    </li>
  );
}

function standalone(): boolean {
  return window.matchMedia?.("(display-mode: standalone)").matches || (navigator as { standalone?: boolean }).standalone === true;
}

async function bioEnv(): Promise<BioEnv> {
  const hasWebAuthn = typeof window.PublicKeyCredential === "function";
  let platformAuth: boolean | null = null;
  try {
    platformAuth = hasWebAuthn ? await window.PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable() : false;
  } catch {
    platformAuth = null;
  }
  return { ua: navigator.userAgent, secure: window.isSecureContext, hasWebAuthn, platformAuth, standalone: standalone() };
}

/**
 * After the new password and sign-in, before the app: location, fingerprint / Face ID, notifications — each asked with a
 * tap (browsers only show their permission prompt after a tap). The fingerprint registration stays REQUIRED when the
 * company asks for it and the phone can do it; location and notifications can be done later (a reminder stays on Home).
 */
export function PermissionsSetup({ user, locationPolicy, biometric, onDone }: {
  user: SessionUser;
  locationPolicy: LocationPolicy;
  biometric: BiometricState | undefined;
  onDone: () => void;
}) {
  const os = deviceInfo(navigator.userAgent).os;
  const needLocation = locationPolicy !== "none";
  const needBio = !!biometric && biometric.policy === "required";

  // ---- location
  const [geo, setGeo] = useState<Status>("todo");
  const [geoText, setGeoText] = useState<string | null>(null);
  const [geoDiag, setGeoDiag] = useState<string | null>(null);
  const isStandalone = standalone();
  const geoCtx = (blockedBy?: GeoContext["blockedBy"]): GeoContext => ({ blockedBy, standalone: isStandalone, host: location.host });
  // Chrome's own answer, read without asking: "denied" = blocked inside Chrome (site settings, or blocked by Chrome
  // itself after a few dismissed prompts). Checked again when the employee comes back from the settings.
  const recheck = useCallback(async () => {
    if (!needLocation || geoGrantedBefore()) { if (needLocation) setGeo("done"); return; }
    const s = await geoPermission();
    if (s === "granted") { setGeo("done"); setGeoText(null); return; }
    if (s === "denied") { setGeo("blocked"); setGeoText(geoHelp("denied", os, geoCtx("chrome"))); setGeoDiag("Chrome: denied"); return; }
    // no longer blocked (changed in the settings): back to the button
    setGeo((g) => (g === "blocked" ? "todo" : g));
    setGeoText((t) => (t ? null : t));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [needLocation, os]);
  useEffect(() => {
    void recheck();
    const onBack = () => document.visibilityState === "visible" && void recheck();
    document.addEventListener("visibilitychange", onBack);
    let status: { onchange: unknown } | null = null;
    void (navigator.permissions?.query({ name: "geolocation" as PermissionName }).then((st) => {
      status = st as unknown as { onchange: unknown };
      st.onchange = () => void recheck();
    }).catch(() => undefined));
    return () => {
      document.removeEventListener("visibilitychange", onBack);
      if (status) status.onchange = null;
    };
  }, [recheck]);
  async function askLocation() {
    setGeo("busy");
    setGeoText(null);
    const r = await readLocation("record");
    if (r.kind === "ok") { setGeo("done"); setGeoDiag(null); return; }
    setGeo("blocked");
    const s = r.kind === "denied" ? await geoPermission() : "unknown";
    // Chrome says "denied": blocked in Chrome. Chrome says granted / would ask: the phone refuses Chrome.
    const by: GeoContext["blockedBy"] = s === "denied" ? "chrome" : s === "granted" || s === "prompt" ? "phone" : undefined;
    setGeoText(geoHelp(r.kind, os, geoCtx(by)));
    setGeoDiag(`Chrome: ${s} · ${r.kind}`);
  }

  // ---- fingerprint / Face ID
  const [hasDevice, setHasDevice] = useState(!!biometric?.has_device);
  const [canBio, setCanBio] = useState<boolean | null>(null);
  const [env, setEnv] = useState<BioEnv | null>(null);
  const [bioBusy, setBioBusy] = useState(false);
  const [bioError, setBioError] = useState<string | null>(null);
  const checkBio = useCallback(async () => {
    setCanBio(null);
    const [can, e] = await Promise.all([supportsPlatformAuthenticator(), bioEnv()]);
    setEnv(e);
    setCanBio(can);
  }, []);
  useEffect(() => { if (needBio && !hasDevice) void checkBio(); }, [needBio, hasDevice, checkBio]);
  async function register() {
    setBioBusy(true);
    setBioError(null);
    try {
      await registerDevice(api);
      const state = await api.getAttendanceState();
      if (state.biometric?.has_device) setHasDevice(true);
      else setBioError(tr("لم يكتمل تسجيل البصمة لهذا الجهاز. حاول مرة أخرى.", "Fingerprint registration on this phone did not finish. Try again."));
    } catch (e) {
      const err = e instanceof AppError ? e : new AppError("unknown", String(e));
      setBioError(ERROR_TEXT[err.code]);
    } finally {
      setBioBusy(false);
    }
  }
  const bioStatus: Status = hasDevice ? "done" : bioBusy || canBio === null ? "busy" : canBio ? "todo" : "blocked";

  // ---- notifications
  const [push, setPush] = useState<PushState | null>(null);
  const [pushBusy, setPushBusy] = useState(false);
  const [pushText, setPushText] = useState<string | null>(null);
  useEffect(() => { void readPushState().then(setPush); }, []);
  async function askPush() {
    setPushBusy(true);
    setPushText(null);
    try {
      const keys = await subscribe();
      await api.savePushSubscription(keys);
    } catch (e) {
      const msg = e instanceof Error ? e.message : "";
      setPushText(msg === "denied"
        ? tr("رفضت الإشعارات. فعّلها من إعدادات الهاتف ← التطبيقات ← المتصفح (أو وقتي) ← الإشعارات.", "You declined notifications. Turn them on in phone settings → Apps → the browser (or Waqti) → Notifications.")
        : msg === "dismissed" ? tr("لم تُفعَّل. اضغط الزر مرة أخرى واختر «سماح».", "Not turned on. Tap the button again and choose “Allow”.")
        : tr("تعذّر تفعيل الإشعارات على هذا الجهاز. حاول لاحقًا من تبويب الإشعارات.", "Could not turn on notifications on this device. Try later from the reminders screen."));
    } finally {
      setPushBusy(false);
      setPush(await readPushState());
    }
  }
  const pushStatus: Status = push === null || pushBusy ? "busy" : push === "on" ? "done" : push === "off" ? "todo" : "blocked";

  // The company rule stays: a phone that CAN register must register before the app opens.
  const mustRegister = needBio && !hasDevice && canBio !== false;
  const allDone = (!needLocation || geo === "done") && (!needBio || hasDevice) && pushStatus === "done";
  function finish() {
    markSetupSeen(user.id);
    onDone();
  }

  return (
    <main className="center-screen">
      <section className="card setup" aria-labelledby="perm-title">
        <h2 id="perm-title" className="pad__title">{tr("جهّز هاتفك للبصمة", "Get your phone ready")}</h2>
        <p className="hint">{tr("اضغط كل زر، واختر «سماح» عندما يسألك الهاتف. هذا مرة واحدة فقط.", "Tap each button and choose “Allow” when the phone asks. Only once.")}</p>
        <ol className="setup__list">
          {needLocation && (
            <Step icon="pin" title={tr("الموقع (GPS)", "Location (GPS)")} status={geo}>
              {geo !== "done" && <p className="hint">{tr("نحتاج موقعك عند تسجيل الحضور والانصراف فقط.", "We need your location only when you check in and out.")}</p>}
              {geoText && <Banner kind="warning" className="u-pre-line">{geoText}</Banner>}
              {geo === "blocked" && os === "android" && isStandalone && (
                <a className="btn btn--block" href={chromeTabUrl(location.href)}>{tr("افتح وقتي في Chrome لتعديل الإذن", "Open Waqti in Chrome to change the permission")}</a>
              )}
              {geoDiag && <p className="hint">{geoDiag}</p>}
              {geo !== "done" && (
                <Button variant="primary" block onClick={askLocation} disabled={geo === "busy"} aria-busy={geo === "busy"}>
                  {geo === "busy" ? tr("جارٍ تحديد موقعك…", "Getting your location…") : tr("السماح بالموقع", "Allow location")}
                </Button>
              )}
            </Step>
          )}
          {needBio && (
            <Step icon="fingerprint" title={os === "ios" ? tr("Face ID أو البصمة", "Face ID or fingerprint") : tr("البصمة", "Fingerprint")} status={bioStatus}>
              {!hasDevice && canBio && (
                <>
                  <p className="hint">{tr("يُسجَّل هاتف واحد لحسابك. شركتك تطلب هذه الخطوة.", "One phone is registered to your account. Your company requires this step.")}</p>
                  {bioError && <Banner kind="error" onClose={() => setBioError(null)}>{bioError}</Banner>}
                  <Button variant="primary" block onClick={register} disabled={bioBusy} aria-busy={bioBusy}>
                    {bioBusy ? tr("جارٍ التسجيل…", "Registering…") : os === "ios" ? tr("تسجيل Face ID", "Register Face ID") : tr("تسجيل البصمة", "Register fingerprint")}
                  </Button>
                </>
              )}
              {!hasDevice && canBio === false && env && (
                <>
                  <Banner kind="warning">{BIO_HELP[bioReason(env)]}</Banner>
                  <p className="setup__diag" dir="auto">{diagLine(env)}</p>
                  <Button variant="ghost" block onClick={() => void checkBio()}>{tr("أعد الفحص", "Check again")}</Button>
                  <p className="hint">{tr("إن لم ينجح: تستطيع المتابعة، وستُعلَّم بصماتك للمراجعة من الإدارة.", "If it fails, you can continue; your punches will be flagged for the administration to review.")}</p>
                </>
              )}
            </Step>
          )}
          <Step icon="bell" title={tr("الإشعارات (تذكير البصمة)", "Notifications (punch reminders)")} status={pushStatus}>
            {push === "off" && (
              <>
                <p className="hint">{tr("يصلك تذكير قبل بداية الدوام بـ 5 دقائق، وعند نهايته.", "You get a reminder 5 minutes before your shift starts, and when it ends.")}</p>
                <Button variant="primary" block onClick={askPush} disabled={pushBusy} aria-busy={pushBusy}>
                  {pushBusy ? tr("جارٍ التفعيل…", "Turning on…") : tr("تفعيل الإشعارات", "Turn on notifications")}
                </Button>
              </>
            )}
            {push === "ios_install" && (
              <Banner kind="warning">{tr("في الآيفون تعمل الإشعارات من التطبيق المثبّت فقط: اضغط زر المشاركة ثم «إضافة إلى الشاشة الرئيسية»، وافتح وقتي من أيقونته، ثم فعّل الإشعارات.", "On iPhone, notifications only work from the installed app: tap Share, then “Add to Home Screen”, open Waqti from its icon, then turn on notifications.")}</Banner>
            )}
            {push === "denied" && (
              <Banner kind="warning">{tr("الإشعارات ممنوعة لهذا التطبيق. فعّلها من إعدادات الهاتف ← التطبيقات ← المتصفح (أو وقتي) ← الإشعارات.", "Notifications are blocked for this app. Turn them on in phone settings → Apps → the browser (or Waqti) → Notifications.")}</Banner>
            )}
            {push === "unsupported" && <p className="hint">{tr("هذا المتصفح لا يدعم الإشعارات. جرّب Chrome في الأندرويد.", "This browser does not support notifications. Try Chrome on Android.")}</p>}
            {pushText && <Banner kind="warning">{pushText}</Banner>}
          </Step>
        </ol>
        <Button variant="primary" block onClick={finish} disabled={mustRegister}>
          {allDone ? tr("ابدأ", "Start") : mustRegister ? tr("سجّل البصمة أولًا", "Register your fingerprint first") : tr("متابعة", "Continue")}
        </Button>
        {!allDone && !mustRegister && <p className="hint">{tr("تستطيع إكمال الباقي لاحقًا من صفحة حسابك.", "You can finish the rest later from your profile.")}</p>}
      </section>
    </main>
  );
}
