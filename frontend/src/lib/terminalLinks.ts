// The two session links (card 777): GET /api/settings/terminal — the Terminal URL template and the iTerm attach
// command, once two .env keys. A fresh install has none (revision and doc null): the
// Hello screen's Links step and Settings → Terminal save the first. The server validates; these are the reasons the
// form can tell before it asks, and the preview of what a session row will show.
import { t } from "../i18n/settings";

export const TERMINAL_KEY = "/api/settings/terminal";
// the fields' placeholders: example values, not words (the same in every locale)
export const URL_EXAMPLE = "https://term.example.org/code/#s={session}&sock={socket}";
export const ATTACH_EXAMPLE = "ssh -t devbox tmux attach -t {session}";

export type LinksDoc = { terminal_url: string; ssh_attach: string };
export type TerminalSettingsData = {
  revision: { id: number; author: string; at: number } | null;
  doc: LinksDoc | null;
  keys: Record<keyof LinksDoc, { env: string; about: string }>;
  history: { id: number; author: string; at: number }[];
  revisions: number;
};

export const emptyDraft = (data: TerminalSettingsData | undefined): LinksDoc =>
  data?.doc ? { ...data.doc } : { terminal_url: "", ssh_attach: "" };

// why Save is off, or null: the form's own checks (the server's are the same, and it answers with its reason)
export function linksRefusal(d: LinksDoc, saved: LinksDoc | null, busy: boolean): string | null {
  if (busy) return t("terminal.saving");
  if (!d.terminal_url.trim()) return t("terminal.needUrl");
  if (!/^https?:\/\/[^\s/]+/i.test(d.terminal_url)) return t("terminal.urlScheme");
  if (!d.terminal_url.includes("{session}"))
    return t("terminal.needSession", { field: t("terminal.url"), session: "{session}" });
  if (!d.ssh_attach.trim()) return t("terminal.needAttach");
  if (!d.ssh_attach.includes("{session}"))
    return t("terminal.needSession", { field: t("terminal.attach"), session: "{session}" });
  if (saved && saved.terminal_url === d.terminal_url && saved.ssh_attach === d.ssh_attach)
    return t("terminal.unchanged");
  return null;
}

// a quote for a POSIX shell, as the server's Shellwords.escape: what the iTerm button copies for `name`
export function shellQuote(name: string): string {
  if (name === "") return "''";
  return name.replace(/[^A-Za-z0-9_\-.,:+/@\n]/g, "\\$&").replace(/\n/g, "'\n'");
}

// what a session row shows for a session `name` (the server substitutes the same way)
export function preview(d: LinksDoc, name: string, socket = "default"): { url: string; attach: string } {
  return {
    url: d.terminal_url
      .replaceAll("{session}", encodeURIComponent(name))
      .replaceAll("{socket}", encodeURIComponent(socket)),
    attach: d.ssh_attach.replaceAll("{session}", shellQuote(name)),
  };
}
