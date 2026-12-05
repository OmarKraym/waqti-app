import { IOS_INSTALL_TEXT, MANUAL_INSTALL_TEXT, type ProfileInstallState } from "../lib/install";
import { Icon } from "./Icon";
import { tr } from "../lib/i18n";

/**
 * The install card of the profile page. It has no close button: it stays until the app is installed (Omar, 2026-12-05).
 * Android / Chrome with the browser's prompt: «تثبيت» shows its dialog. iPhone: the Safari instruction, always shown.
 * No prompt (declined once, or not offered yet): the browser-menu instruction, so it is never a dead button.
 */
export function InstallCard({ view, onInstall }: { view: Exclude<ProfileInstallState, "hidden">; onInstall: () => void }) {
  return (
    <section className="install-line install-line--card" aria-label={tr("تثبيت التطبيق", "Install the app")}>
      <Icon name="phone" className="install-line__icon" />
      <div className="install-line__body">
        <p className="install-line__text">{tr("ثبّت وقتي على شاشتك الرئيسية", "Install Waqti on your home screen")}</p>
      </div>
      {view === "prompt" && <button className="btn btn--sm" type="button" onClick={onInstall}>{tr("تثبيت", "Install")}</button>}
      {view === "ios" && <p className="install-line__help">{IOS_INSTALL_TEXT}</p>}
      {view === "manual" && <p className="install-line__help">{MANUAL_INSTALL_TEXT}</p>}
    </section>
  );
}
