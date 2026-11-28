// /settings/git-hosts — Git hosts: the git host busyyaks reads (GitHub now, GitLab coming soon). Optional:
// with none connected every page that needs one says so and links here. The cards are components/GitHosts.tsx, the
// same the /hello wizard's Git host step shows.
import { GitHosts } from "../components/GitHosts";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";

export function GitHostsSettings() {
  useTitle(t("gitHosts.tabTitle"));
  return (
    <div className="gith">
      <h1>{t("gitHosts.heading")}</h1>
      <p className="muted gith-meta">{t("gitHosts.meta")}</p>
      <GitHosts />
    </div>
  );
}
