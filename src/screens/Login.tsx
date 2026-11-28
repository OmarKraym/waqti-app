import { useEffect, useState, type FormEvent } from "react";
import { api } from "../lib/client";
import { AppError, ERROR_TEXT } from "../lib/errors";
import { takeSignoutReason } from "../lib/signoutReason";
import { clearDeviceHint, readDeviceHint } from "../lib/bioDevice";
import { readLastEmail, saveLastEmail } from "../lib/localSettings";
import { loginWithFingerprint, supportsPlatformAuthenticator } from "../lib/biometric";
import { useInstall } from "../hooks";
import { Button, Icon, InstallLine, PasswordInput } from "../components";
import { tr } from "../lib/i18n";

export function Login() {
  const [email, setEmail] = useState(() => readLastEmail() ?? "");
  const [prefilled] = useState(() => readLastEmail() !== null);
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  // Signed out by the app (another phone, or an unbind): say why, once.
  const [error, setError] = useState<string | null>(() => {
    const why = takeSignoutReason();
    return why ? ERROR_TEXT[why] : null;
  });
  // After sign-out the phone still knows its registered fingerprint: offer it (the password form stays below).
  const [bioReady, setBioReady] = useState(false);
  // Installing the app is offered here, before sign-in (the browser's prompt is captured at start-up, see lib/install.ts).
  const install = useInstall();

  useEffect(() => {
    let alive = true;
    if (readDeviceHint()) {
      supportsPlatformAuthenticator().then((ok) => {
        if (alive) setBioReady(ok);
      });
    }
    return () => {
      alive = false;
    };
  }, []);

  async function bioLogin() {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      const signedIn = await loginWithFingerprint(api);
      if (!signedIn) setBusy(false); // cancelled the prompt: stay here, no message
      // otherwise the app switches screens on the auth change
    } catch (err) {
      const code = err instanceof AppError ? err.code : "unknown";
      if (code === "device_not_registered") {
        clearDeviceHint();
        setBioReady(false);
        setError(tr("هذا الهاتف لم يعد مسجّلًا للبصمة. ادخل بكلمة المرور.", "This phone is no longer registered for fingerprints. Use your password."));
      } else if (code === "login_disabled") {
        clearDeviceHint(); // the employee switched it off in the profile: the button goes away
        setBioReady(false);
        setError(ERROR_TEXT.login_disabled);
      } else {
        setError(code === "network" ? tr("تعذّر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.", "Could not reach the server. Check your internet and try again.") : ERROR_TEXT[code]);
      }
      setBusy(false);
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      await api.signIn(email.trim(), password);
      saveLastEmail(email);
      // App switches screens on the auth change.
    } catch (err) {
      const code = err instanceof AppError ? err.code : "unknown";
      setError(code === "network" ? tr("تعذّر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.", "Could not reach the server. Check your internet and try again.") : ERROR_TEXT[code]);
      setBusy(false);
    }
  }

  return (
    <main className="auth">
      <form className="auth__card" onSubmit={submit} autoComplete="on" noValidate>
        <div className="auth__head">
          <img src={`${import.meta.env.BASE_URL}icons/icon.svg`} alt="" className="auth__logo" width={64} height={64} />
          <h1>{tr("وقتي", "Waqti")}</h1>
        </div>

        {bioReady && (
          <>
            <Button variant="primary" block className="auth__bio" type="button" onClick={bioLogin} disabled={busy}>
              <Icon name="fingerprint" />
              {busy ? tr("جارٍ التحقق…", "Checking…") : tr("ادخل بالبصمة", "Sign in with fingerprint")}
            </Button>
            <p className="auth__or"><span>{tr("أو بكلمة المرور", "or with your password")}</span></p>
          </>
        )}

        <label className="field">
          <span>{tr("البريد الإلكتروني", "Email")}</span>
          <input
            type="email"
            dir="ltr"
            inputMode="email"
            autoComplete="username"
            name="email"
            id="email"
            autoCapitalize="none"
            autoCorrect="off"
            spellCheck={false}
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
        </label>

        <label className="field">
          <span>{tr("كلمة المرور", "Password")}</span>
          <PasswordInput
            autoComplete="current-password"
            name="password"
            autoFocus={prefilled && !readDeviceHint()}
            required
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
        </label>

        <p className="form__error" role="alert">{error}</p>

        <Button variant={bioReady ? "default" : "primary"} block type="submit" disabled={busy || !email || !password}>
          {busy ? tr("جارٍ الدخول…", "Signing in…") : tr("تسجيل الدخول", "Sign in")}
        </Button>
        <p className="auth__foot">{tr("ستبقى مسجّلًا على هذا الجهاز حتى تسجّل الخروج.", "You stay signed in on this device until you sign out.")}</p>
        {install.view !== "hidden" && <InstallLine kind={install.view} onInstall={install.install} onClose={install.close} />}
      </form>
    </main>
  );
}
