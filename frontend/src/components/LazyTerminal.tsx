import { Component, lazy, Suspense, type ComponentProps, type ReactNode } from "react";
import { Loading } from "./States";
import { t } from "../i18n/project";

// xterm.js (≈ a third of the bundle) loads only when a terminal opens, in its own chunk: every other page starts
// without it — on a slow link, seconds less of a blank page. Same props as LiveTerminal. A chunk that fails to load
// (offline, a deploy replaced it) is said where the terminal would be, in words (the browser's error in the hover),
// never a crashed page; any other error inside the terminal is said in its own words. Both offer Reload page: the
// browser keeps a failed module import for the page's life (Chromium measured: importing the same chunk again after
// the network came back rejects with the same error), so only a reload can fetch it again.
type Props = ComponentProps<typeof import("./LiveTerminal").LiveTerminal>;

// the import's own rejection, tagged so the boundary tells it from a render error of the loaded terminal
export class ChunkLoadError extends Error {
  constructor(cause: unknown) {
    super(cause instanceof Error ? cause.message : String(cause));
    this.name = "ChunkLoadError";
  }
}

const Live = lazy(() =>
  import("./LiveTerminal").then(
    (m) => ({ default: m.LiveTerminal }),
    (e: unknown) => {
      throw new ChunkLoadError(e);
    },
  ),
);

class TerminalBoundary extends Component<{ children: ReactNode }, { error: Error | null }> {
  state: { error: Error | null } = { error: null };

  static getDerivedStateFromError(error: unknown) {
    return { error: error instanceof Error ? error : new Error(String(error)) };
  }

  render() {
    const { error } = this.state;
    if (!error) return this.props.children;
    const why = error.message || error.name;
    return (
      <div className="flash bad terminal-load" role="alert">
        <i className="dot bad" />
        {error instanceof ChunkLoadError ? (
          <span title={why}>{t("term.didNotLoad")}</span>
        ) : (
          <span>{t("term.failed", { why })}</span>
        )}
        <button type="button" className="btn small" onClick={() => window.location.reload()}>
          {t("term.reload")}
        </button>
      </div>
    );
  }
}

export function LiveTerminal(props: Props) {
  return (
    <TerminalBoundary>
      <Suspense fallback={<Loading what={t("term.loading")} />}>
        <Live {...props} />
      </Suspense>
    </TerminalBoundary>
  );
}
