import { useState } from "react";
import { registerDevice } from "../lib/biometric";
import { api } from "../lib/client";
import { AppError, ERROR_TEXT } from "../lib/errors";
import { Banner, Icon, Button } from "../components";
import { tr } from "../lib/i18n";

/** Shown in place of the punch button until this phone is registered (company requires the fingerprint). */
export function DeviceSetup({ onDone, onSignOut }: { onDone: () => void; onSignOut?: () => void }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function register() {
    setBusy(true);
    setError(null);
    try {
      await registerDevice(api);
      onDone();
    } catch (e) {
      const err = e instanceof AppError ? e : new AppError("unknown", String(e));
      setError(ERROR_TEXT[err.code]);
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="card pad device-setup" aria-labelledby="device-setup-title">
      <Icon name="phone" className="pad__icon" />
      <h2 id="device-setup-title" className="pad__title">{tr("سجّل بصمتك لهذا الجهاز", "Register your fingerprint on this phone")}</h2>
      <p className="u-muted">
        {tr("يُسجَّل هاتف واحد فقط لحسابك. لتغييره لاحقًا اطلب من الإدارة إلغاء القديم.", "Only one phone can be registered to your account. To change it later, ask the administration to remove the old one.")}
      </p>
      {error && <Banner kind="error" onClose={() => setError(null)}>{error}</Banner>}
      <Button variant="primary" block onClick={register} disabled={busy} aria-busy={busy}>
        {busy ? tr("جارٍ التسجيل…", "Registering…") : tr("تسجيل البصمة", "Register fingerprint")}
      </Button>
      {onSignOut && (
        <Button variant="quiet" block onClick={onSignOut} disabled={busy}>{tr("تسجيل الخروج", "Sign out")}</Button>
      )}
    </section>
  );
}
