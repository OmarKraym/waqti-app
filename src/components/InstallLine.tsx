import { useState } from "react";
import { IOS_INSTALL_TEXT } from "../lib/install";
import { Icon } from "./Icon";
import { tr } from "../lib/i18n";

/**
 * A calm line on the login screen (the only place; inside the app it never shows) that offers installing the app. Android / Chrome: «تثبيت» shows the browser's own dialog.
 * iPhone: there is no dialog, so «كيف؟» opens the instruction the app already uses. The × hides it for the session.
 */
export function InstallLine({ kind, onInstall, onClose }: { kind: "prompt" | "ios"; onInstall: () => void; onClose: () => void }) {
  const [help, setHelp] = useState(false);
  return (
    <section className="install-line" aria-label={tr("تثبيت التطبيق", "Install the app")}>
      <Icon name="phone" className="install-line__icon" />
      <div className="install-line__body">
        <p className="install-line__text">{tr("ثبّت وقتي على شاشتك الرئيسية", "Install Waqti on your home screen")}</p>
      </div>
      {kind === "prompt"
        ? <button className="btn btn--sm" type="button" onClick={onInstall}>{tr("تثبيت", "Install")}</button>
        : <button className="btn btn--sm" type="button" aria-expanded={help} onClick={() => setHelp((v) => !v)}>{help ? tr("إخفاء", "Hide") : tr("كيف؟", "How?")}</button>}
      <button className="install-line__close" type="button" aria-label={tr("إغلاق", "Close")} onClick={onClose}><Icon name="close" /></button>
      {kind === "ios" && help && <p className="install-line__help">{IOS_INSTALL_TEXT}</p>}
    </section>
  );
}
