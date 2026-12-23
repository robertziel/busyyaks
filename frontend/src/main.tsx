import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { BrowserRouter } from "react-router-dom";
import { App } from "./App";
import { keepRemote, sessionStore } from "./lib/connection";
import { initLang, langError } from "./lib/lang";
import { loadMonoFace } from "./lib/monoFace";
import { LangBroken } from "./components/Lang";
import "./styles/projects.css";
import "./styles/reports.css";
import "./styles/components.css";
import "./styles/tiles.css";
import "./styles/today.css";
import "./styles/customize.css";
import "./styles/agents.css";
import "./vendor/agents_kanban/styles/kanban.css";
import "./styles/spa.css";
import "./styles/search.css";
import "./styles/github.css";
import "./styles/appearance.css";
import "./styles/keys.css";
import "./styles/updates.css";
import "./styles/session-boards.css";
import "./styles/connection.css";
import "./styles/mascot.css";
import "./styles/waiting.css";
import "./styles/terminal.css";
import "./styles/hello.css";
import "./styles/runtime.css";
import "./styles/mcp-activity.css";
import "./styles/agent-usage.css";
import "./styles/dictation.css";
import "./styles/git-hosts.css";
import "./styles/terminal-links.css";
import "./styles/install.css";
import "./styles/sandbox.css";
import "./styles/project-rules.css";
import "./styles/agent-rules.css";
import "./styles/pr-preview.css";
import "./styles/density.css"; // the compact density, over every page stylesheet by its :root[data-density] selector
import "./styles/touch.css"; // a finger's targets (pointer: coarse), in both densities
import "./styles/controls.css";

const root = document.getElementById("root");
if (!root) throw new Error("#root missing from the shell (app/templates/app.html.erb)");
// the mono face is fetched now, not when its first text is painted: nothing is drawn twice (lib/monoFace.ts)
loadMonoFace(getComputedStyle(document.documentElement).getPropertyValue("--mono"));
// a stored language that is no locale: no page starts in a language nobody chose — the error and the choices instead
const broken = langError();
if (broken) createRoot(root).render(<LangBroken error={broken} />);
else {
  initLang();
  keepRemote(window.location.search, sessionStore());
  createRoot(root).render(
    <StrictMode>
      <BrowserRouter>
        <App />
      </BrowserRouter>
    </StrictMode>,
  );
}
