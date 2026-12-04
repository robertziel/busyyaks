// /settings/terminal — Terminal (card 777): the two links every agent session row shows (the Terminal link and the
// iTerm attach command), once .env keys. The form is components/TerminalLinks.tsx, the same the /hello wizard's Links
// step shows.
import { TerminalLinks } from "../components/TerminalLinks";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";

export function TerminalSettings() {
  useTitle(t("terminal.tabTitle"));
  return (
    <div className="tl">
      <h1>{t("terminal.heading")}</h1>
      <p className="muted tl-meta">{t("terminal.meta")}</p>
      <TerminalLinks />
    </div>
  );
}
