// Click to copy: the text is the button. "copied ✓" for a moment; a refused clipboard (no HTTPS, denied) says so.
import { useState, type ReactNode } from "react";
import { t } from "../i18n/shell";

export function CopyChip({
  text,
  children,
  title,
  className = "",
}: {
  text: string;
  children?: ReactNode;
  title?: string;
  className?: string;
}) {
  const [state, setState] = useState<"idle" | "done" | "fail">("idle");
  const copy = () => {
    if (!navigator.clipboard) {
      setState("fail");
      return;
    }
    navigator.clipboard.writeText(text).then(
      () => setState("done"),
      () => setState("fail"),
    );
    window.setTimeout(() => setState("idle"), 1500);
  };
  return (
    <button
      type="button"
      className={`copychip ${state} ${className}`}
      onClick={copy}
      title={title ?? t("copy.title", { text })}
      aria-label={title ?? t("copy.aria", { text })}
    >
      {children ?? <code>{text}</code>}
      <span className="copystate" aria-live="polite">
        {state === "done" ? t("copy.done") : state === "fail" ? t("copy.refused") : ""}
      </span>
    </button>
  );
}

// Copies the ssh + tmux attach command for your own terminal (iTerm): paste and you are in the session.
export function ItermCopy({ command }: { command: string | null }) {
  if (!command) return null; // no session links saved yet (Settings → Terminal)
  return (
    <CopyChip text={command} className="itermcopy" title={t("copy.iterm", { command })}>
      <span className="termlink">{t("copy.itermLink")}</span>
    </CopyChip>
  );
}

export function ClaudeLink({ url, name }: { url: string | null; name: string }) {
  if (!url) return null; // no Remote Control session for this one (not started with --remote-control, or Hermes)
  return (
    <a
      className="termlink claudelink"
      href={url}
      target="_blank"
      rel="noopener"
      title={t("copy.claudeTitle", { name })}
    >
      {t("copy.claudeLink")}
    </a>
  );
}

export function TerminalLink({ url, name }: { url: string | null; name: string }) {
  if (!url) return null; // no session links saved yet (Settings → Terminal)
  return (
    <a className="termlink" href={url} target="_blank" rel="noopener" title={t("copy.terminalTitle", { name })}>
      {t("copy.terminalLink")}
    </a>
  );
}
