import { Link, Navigate, Route, Routes, useLocation } from "react-router-dom";
import { FlashProvider } from "./components/Flash";
import { Layout } from "./components/Layout";
import { Mascot } from "./components/Mascot";
import { useTitle } from "./lib/title";
import { t, tx } from "./i18n/shell";
import { needsSetup } from "./lib/setupGate";
import { Commit } from "./routes/Commit";
import { GitHub } from "./routes/GitHub";
import { SessionBoards } from "./routes/SessionBoards";
import { Hello } from "./routes/Hello";
import { Components } from "./routes/Components";
import { Project } from "./routes/Project";
import { Projects } from "./routes/Projects";
import { Report } from "./routes/Report";
import { Reports } from "./routes/Reports";
import { Settings } from "./routes/Settings";
import { AgentRulesSettings } from "./routes/AgentRulesSettings";
import { DailyReportSettings } from "./routes/DailyReportSettings";
import { DictationSettings } from "./routes/DictationSettings";
import { GitHostsSettings } from "./routes/GitHostsSettings";
import { TerminalSettings } from "./routes/TerminalSettings";
import { InstallSettings } from "./routes/InstallSettings";
import { AppearanceSettings } from "./routes/AppearanceSettings";
import { RuntimeSettings } from "./routes/RuntimeSettings";
import { McpActivity } from "./routes/McpActivity";
import { AgentUsage } from "./routes/AgentUsage";
import { ShortcutsSettings } from "./routes/ShortcutsSettings";
import { UpdateSettings } from "./routes/UpdateSettings";
import { Today } from "./routes/Today";

function NotFound() {
  const { pathname } = useLocation();
  useTitle(t("notFound.pageTitle"));
  return (
    <Mascot scene="lost" title={t("notFound.title")}>
      <p className="mascot-detail">{tx("notFound.detail", { path: <code>{pathname}</code> })}</p>
      <p className="mascot-links">
        <Link to="/">{t("nav.today")}</Link> · <Link to="/projects">{t("nav.projects")}</Link> ·{" "}
        <Link to="/reports">{t("nav.reports")}</Link>
      </p>
    </Mascot>
  );
}

// a fresh install (nobody finished the hello screen yet): every page opens /hello first
function SetupGate() {
  const { pathname } = useLocation();
  return needsSetup() && pathname !== "/hello" ? <Navigate to="/hello" replace /> : <Layout />;
}

export function App() {
  return (
    <FlashProvider>
      <Routes>
        <Route path="hello" element={<Hello />} />
        <Route element={<SetupGate />}>
          <Route index element={<Today />} />
          <Route path="projects" element={<Projects />} />
          <Route path="projects/*" element={<Project />} />
          <Route path="reports" element={<Reports />} />
          <Route path="reports/components" element={<Components />} />
          <Route path="reports/:id" element={<Report />} />
          <Route path="commit/:sha" element={<Commit />} />
          <Route path="github" element={<GitHub />} />
          <Route path="session-boards" element={<SessionBoards />} />
          <Route path="settings" element={<Settings />} />
          <Route path="settings/agent-rules" element={<AgentRulesSettings />} />
          <Route path="settings/daily-report" element={<DailyReportSettings />} />
          <Route path="settings/appearance" element={<AppearanceSettings />} />
          <Route path="settings/runtime" element={<RuntimeSettings />} />
          <Route path="settings/mcp-activity" element={<McpActivity />} />
          <Route path="usage" element={<AgentUsage />} />
          <Route path="settings/dictation" element={<DictationSettings />} />
          <Route path="settings/git-hosts" element={<GitHostsSettings />} />
          <Route path="settings/terminal" element={<TerminalSettings />} />
          <Route path="settings/install" element={<InstallSettings />} />
          <Route path="settings/shortcuts" element={<ShortcutsSettings />} />
          <Route path="settings/updates" element={<UpdateSettings />} />
          <Route path="*" element={<NotFound />} />
        </Route>
      </Routes>
    </FlashProvider>
  );
}
