// Spotlight for the whole app, and its command palette (card #752): the registry's actions (lib/keymap,
// each with its keys), a switch to every skin and every settings page are rows too; `>` searches the commands only. The nav field opens a full-page results sheet; everything works from the
// keyboard like macOS Spotlight: ⌘K / Ctrl+K anywhere opens (and closes), typing searches every source
// (pages, projects, board cards + comments, commits, reports, notes, agent sessions), ↑/↓ move, Tab /
// Shift+Tab jump between groups, Home/End, ↵ opens, ⌘↵ / Ctrl+↵ opens in a new tab, Esc clears then closes.
// The first result is the Top Hit; the right pane previews the selected one. The sheet is portalled to <body>:
// the header's backdrop-filter would otherwise be the containing block of its position: fixed.
import { Fragment, useCallback, useEffect, useMemo, useRef, useState, type KeyboardEvent, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { useNavigate } from "react-router-dom";
import { ApiError, apiGet } from "../api";
import { ago } from "../lib/format";
import { saveAppearance, skinApi } from "../lib/appearance";
import { ACTIONS, keyText, onAction, readKeymap, runAction, type ActionId } from "../lib/keymap";
import { isMac } from "../vendor/agents_kanban";
import { choiceLabel } from "./Skin";
import { useFlash } from "./Flash";
import { get as storeGet, set as storeSet } from "../lib/store";
import { ProjectIcon } from "./ProjectIcon";
import type { SearchData, SearchGroup, SearchItem, SearchKind } from "../types";
import { t } from "../i18n/shell";

// the app's own pages, in the current locale (a function: never read at import)
const pages = (): SearchItem[] => [
  { kind: "page", title: t("nav.today"), subtitle: t("search.page.todaySub"), href: "/" },
  { kind: "page", title: t("nav.projects"), subtitle: t("search.page.projectsSub"), href: "/projects" },
  { kind: "page", title: t("nav.reports"), subtitle: t("search.page.reportsSub"), href: "/reports" },
  {
    kind: "page",
    title: t("search.page.components"),
    subtitle: t("search.page.componentsSub"),
    href: "/reports/components",
  },
  { kind: "page", title: t("nav.github"), subtitle: t("search.page.githubSub"), href: "/github" },
  ...(
    [
      ["settings.appearance", "/settings/appearance"],
      ["settings.agents", "/settings"],
      ["settings.agentRules", "/settings/agent-rules"],
      ["settings.dailyReport", "/settings/daily-report"],
      ["settings.runtime", "/settings/runtime"],
      ["settings.mcpActivity", "/settings/mcp-activity"],
      ["settings.usage", "/usage"],
      ["settings.gitHosts", "/settings/git-hosts"],
      ["settings.terminal", "/settings/terminal"],
      ["settings.install", "/settings/install"],
      ["settings.dictation", "/settings/dictation"],
      ["settings.shortcuts", "/settings/shortcuts"],
      ["settings.updates", "/settings/updates"],
    ] as const
  ).map(([key, href]): SearchItem => ({ kind: "page", title: t(key), subtitle: t("search.page.settingsSub"), href })),
];

// the palette's commands: the registry's actions (but search itself) with this browser's keys, then a switch to each
// skin. href = "action:<id>" | "skin:<key>": run, never navigated to, never kept in Recent
const ACTION_HREF = "action:";
const SKIN_HREF = "skin:";
const commands = (): SearchItem[] => {
  const mac = isMac(navigator.platform);
  const map = readKeymap(mac);
  const skin = skinApi();
  return [
    ...ACTIONS.filter((a) => a.id !== "search").map((a): SearchItem => ({
      kind: "command",
      title: a.label(),
      subtitle: map[a.id].combos.map((c) => keyText(c, mac)).join(" · ") || undefined,
      href: `${ACTION_HREF}${a.id}`,
    })),
    ...skin.choices.map((c): SearchItem => ({
      kind: "command",
      title: t("search.cmd.skin", { name: choiceLabel(skin, c) }),
      subtitle: c === skin.get() ? t("search.cmd.current") : undefined,
      href: `${SKIN_HREF}${c}`,
    })),
  ];
};
function commandHits(q: string): SearchItem[] {
  const s = q.trim().toLowerCase();
  if (!s) return commands();
  return commands().filter((c) => c.title.toLowerCase().includes(s) || (c.subtitle || "").toLowerCase().includes(s));
}
const kindLabel = (k: SearchKind): string => t(`search.kind.${k}`);
const RECENT_KEY = "busyyaks.search.recent-items";
const RECENT_MAX = 8;

type Row = { group: string; item: SearchItem; id: string };

const isSearchItem = (x: unknown): x is SearchItem =>
  typeof x === "object" &&
  x !== null &&
  "href" in x &&
  typeof x.href === "string" &&
  "title" in x &&
  typeof x.title === "string" &&
  "kind" in x &&
  typeof x.kind === "string";

function recent(): SearchItem[] {
  try {
    const v: unknown = JSON.parse(storeGet(RECENT_KEY) || "[]"); // stored by an older build too: checked, not trusted
    return Array.isArray(v) ? v.filter(isSearchItem).slice(0, RECENT_MAX) : [];
  } catch {
    return [];
  }
}
function remember(item: SearchItem) {
  const { kind, title, subtitle, href, icon } = item;
  const list = [{ kind, title, subtitle, href, icon }, ...recent().filter((x) => x.href !== href)].slice(0, RECENT_MAX);
  storeSet(RECENT_KEY, JSON.stringify(list));
}

export function mark(text: string | undefined, q: string): ReactNode {
  if (!text) return null;
  const s = q.trim();
  if (!s) return text;
  const out: ReactNode[] = [];
  const low = text.toLowerCase();
  const needle = s.toLowerCase();
  let i = 0;
  let k = 0;
  for (;;) {
    const j = low.indexOf(needle, i);
    if (j < 0) break;
    if (j > i) out.push(text.slice(i, j));
    out.push(<mark key={k++}>{text.slice(j, j + s.length)}</mark>);
    i = j + s.length;
  }
  out.push(text.slice(i));
  return out;
}

function pageHits(q: string): SearchItem[] {
  const s = q.trim().toLowerCase();
  if (!s) return pages();
  return pages().filter((p) => p.title.toLowerCase().includes(s) || (p.subtitle || "").toLowerCase().includes(s));
}

export function Search() {
  const navigate = useNavigate();
  const [open, setOpen] = useState(false);
  const [q, setQ] = useState("");
  const [data, setData] = useState<SearchData | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [active, setActive] = useState(0);
  const input = useRef<HTMLInputElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const opener = useRef<HTMLElement | null>(null);
  const { setFlash } = useFlash();

  const close = useCallback(() => {
    setOpen(false);
    opener.current?.focus?.();
  }, []);
  const show = useCallback(() => {
    opener.current = document.activeElement as HTMLElement | null;
    setOpen(true);
  }, []);

  // its key (⌘K / Ctrl+K by default, lib/keymap) anywhere, or the palette's own row: open / close
  useEffect(() => onAction("search", () => (open ? close() : show())), [open, close, show]);

  useEffect(() => {
    document.body.classList.toggle("search-open", open);
    if (open) requestAnimationFrame(() => input.current?.select());
  }, [open]);

  // debounced fetch, the previous one aborted
  const query = q.trim();
  const idle = !open || !query || query.startsWith(">");
  const asked = `${open}\n${q}`;
  const [seenAsk, setSeenAsk] = useState(asked);
  if (seenAsk !== asked) {
    // a new ask: nothing to look up clears the answer, a lookup is busy until it comes (state adjusted while rendering)
    setSeenAsk(asked);
    if (idle) {
      setData(null);
      setErr(null);
      setBusy(false);
    } else {
      setBusy(true);
    }
  }
  useEffect(() => {
    if (idle) return;
    const s = query;
    const ctl = new AbortController();
    const timer = window.setTimeout(() => {
      apiGet<SearchData>(`/api/search?q=${encodeURIComponent(s)}`, ctl.signal).then(
        (d) => {
          setData(d);
          setErr(null);
          setBusy(false);
        },
        (e: unknown) => {
          if (ctl.signal.aborted) return;
          setErr(e instanceof ApiError ? `${e.status || ""} ${e.message}`.trim() : String(e));
          setBusy(false);
        },
      );
    }, 120);
    return () => {
      ctl.abort();
      window.clearTimeout(timer);
    };
  }, [query, idle]);

  // groups shown: Top Hit, Pages, then the server's groups
  const recentItems = useMemo(() => (open ? recent() : []), [open]);
  const groups: SearchGroup[] = useMemo(() => {
    if (!open) return [];
    const s = q.trim();
    const cmd = { key: "commands", label: t("search.commands") };
    if (s.startsWith(">")) return [{ ...cmd, items: commandHits(s.slice(1)) }];
    const pages = pageHits(s);
    const cmds = commandHits(s);
    if (!s) {
      const rec = recentItems;
      return [
        ...(rec.length ? [{ key: "recent", label: t("search.recent"), items: rec }] : []),
        { key: "pages", label: t("search.pages"), items: pages },
        { ...cmd, items: cmds },
      ];
    }
    const server = data && data.q === s ? data.groups : [];
    const all: SearchGroup[] = [
      ...(pages.length ? [{ key: "pages", label: t("search.pages"), items: pages }] : []),
      ...(cmds.length ? [{ ...cmd, items: cmds }] : []),
      ...server,
    ];
    const firstPage = pages.find((p) => p.title.toLowerCase().startsWith(s.toLowerCase()));
    const top = firstPage ?? all.find((g) => g.items.length)?.items[0];
    if (!top) return all;
    return [
      { key: "top", label: t("search.top"), items: [top] },
      ...all.map((g) => ({ ...g, items: g.items.filter((i) => i !== top) })).filter((g) => g.items.length || g.error),
    ];
  }, [q, data, recentItems, open]);

  const rows: Row[] = useMemo(
    () => groups.flatMap((g) => g.items.map((item, i) => ({ group: g.key, item, id: `sr-${g.key}-${i}` }))),
    [groups],
  );
  const [seenRows, setSeenRows] = useState({ q, data });
  if (seenRows.q !== q || seenRows.data !== data) {
    setSeenRows({ q, data });
    setActive(0);
  }
  const cur = rows[Math.min(active, rows.length - 1)];

  useEffect(() => {
    if (!cur) return;
    document.getElementById(cur.id)?.scrollIntoView({ block: "nearest" });
  }, [cur]);

  const go = (row: Row | undefined, newTab: boolean) => {
    if (!row) return;
    const { href } = row.item;
    if (href.startsWith(ACTION_HREF) || href.startsWith(SKIN_HREF)) {
      close(); // the focus back where it was (a command opens nothing to put it in)
      if (href.startsWith(ACTION_HREF)) runAction(href.slice(ACTION_HREF.length) as ActionId);
      else
        saveAppearance({ skin: href.slice(SKIN_HREF.length) }).catch((err: unknown) =>
          setFlash({
            ok: false,
            text: err instanceof ApiError ? `${err.status} · ${err.message}` : String(err),
            path: window.location.pathname,
          }),
        );
      return;
    }
    remember(row.item);
    if (newTab) {
      window.open(row.item.href, "_blank", "noopener");
      return;
    }
    setOpen(false);
    void navigate(row.item.href); // BrowserRouter: navigate returns nothing to await
  };

  const jumpGroup = (dir: 1 | -1) => {
    if (!rows.length) return;
    const starts = rows.map((r, i) => (i === 0 || rows[i - 1]?.group !== r.group ? i : -1)).filter((i) => i >= 0);
    const at = starts.filter((i) => i <= active).pop() ?? 0;
    const idx = starts.indexOf(at);
    setActive(starts[(idx + dir + starts.length) % starts.length] ?? 0);
  };

  const onKey = (e: KeyboardEvent<HTMLInputElement>) => {
    const n = rows.length;
    switch (e.key) {
      case "ArrowDown":
        e.preventDefault();
        if (n) setActive((a) => (a + 1) % n);
        break;
      case "ArrowUp":
        e.preventDefault();
        if (n) setActive((a) => (a - 1 + n) % n);
        break;
      case "Tab":
        e.preventDefault();
        jumpGroup(e.shiftKey ? -1 : 1);
        break;
      case "Home":
        if (e.ctrlKey || e.metaKey || !q) {
          e.preventDefault();
          setActive(0);
        }
        break;
      case "End":
        if (e.ctrlKey || e.metaKey || !q) {
          e.preventDefault();
          setActive(Math.max(n - 1, 0));
        }
        break;
      case "Enter":
        e.preventDefault();
        go(cur, e.metaKey || e.ctrlKey);
        break;
      case "Escape":
        e.preventDefault();
        if (q) setQ("");
        else close();
        break;
    }
  };

  const total = rows.length;

  return (
    <>
      <button type="button" className="search-trigger" onClick={show} aria-haspopup="dialog" aria-expanded={open}>
        <span className="search-glass" aria-hidden="true" />
        <span className="search-ph">{t("search.trigger")}</span>
        <kbd>⌘K</kbd>
      </button>
      {open &&
        createPortal(
          <div
            className="spotlight"
            role="dialog"
            aria-modal="true"
            aria-label={t("search.label")}
            onMouseDown={(e) => e.target === e.currentTarget && close()}
          >
            <div className="sp-panel">
              <div className="sp-bar">
                <span className="search-glass" aria-hidden="true" />
                <input
                  ref={input}
                  autoFocus
                  onFocus={(e) => e.currentTarget.select()}
                  className="sp-input"
                  value={q}
                  onChange={(e) => setQ(e.target.value)}
                  onKeyDown={onKey}
                  placeholder={t("search.placeholder")}
                  role="combobox"
                  aria-expanded="true"
                  aria-controls="sp-list"
                  aria-activedescendant={cur?.id}
                  aria-autocomplete="list"
                  spellCheck={false}
                  autoComplete="off"
                />
                <span className="sp-state">{busy ? "…" : q.trim() ? `${total}` : ""}</span>
                <kbd>esc</kbd>
              </div>
              <div className="sp-body">
                <div className="sp-list" id="sp-list" role="listbox" ref={list} aria-label={t("search.results")}>
                  {err && <p className="sp-err">{t("search.failed", { error: err })}</p>}
                  {groups.map((g) => (
                    <Fragment key={g.key}>
                      <div className="sp-group" role="presentation">
                        {g.label}
                        {g.total != null && g.total > g.items.length && (
                          <span>{t("search.shownOf", { shown: g.items.length, total: g.total })}</span>
                        )}
                      </div>
                      {g.error && (
                        <p className="sp-err">
                          {g.label}: {g.error}
                        </p>
                      )}
                      {g.items.map((item, i) => {
                        const idx = rows.findIndex((r) => r.group === g.key && r.item === item);
                        const on = idx === active;
                        return (
                          <div
                            key={`${g.key}-${i}`}
                            id={`sr-${g.key}-${i}`}
                            role="option"
                            aria-selected={on}
                            className={`sp-row k-${item.kind}${on ? " on" : ""}${g.key === "top" ? " top" : ""}`}
                            onMouseMove={() => idx !== active && setActive(idx)}
                            onMouseDown={(e) => {
                              e.preventDefault();
                              go(rows[idx], e.metaKey || e.ctrlKey);
                            }}
                          >
                            {item.kind === "project" ? (
                              <ProjectIcon slug={item.title} icon={item.icon} size={26} />
                            ) : (
                              <span className={`sp-ico ico-${item.kind}`} aria-hidden="true" />
                            )}
                            <span className="sp-txt">
                              <span className="sp-title">{mark(item.title, q)}</span>
                              {item.subtitle && <span className="sp-sub">{mark(item.subtitle, q)}</span>}
                            </span>
                            <span className="sp-kind">{kindLabel(item.kind)}</span>
                          </div>
                        );
                      })}
                    </Fragment>
                  ))}
                  {q.trim() && !busy && !err && data && data.q === q.trim() && total === 0 && (
                    <p className="sp-none">{t("search.none", { q: q.trim() })}</p>
                  )}
                </div>
                <Preview item={cur?.item} q={q} />
              </div>
              <div className="sp-keys" aria-hidden="true">
                <span>
                  <kbd>↑</kbd>
                  <kbd>↓</kbd> {t("search.key.move")}
                </span>
                <span>
                  <kbd>tab</kbd> {t("search.key.group")}
                </span>
                <span>
                  <kbd>↵</kbd> {t("search.key.open")}
                </span>
                <span>
                  <kbd>⌘</kbd>
                  <kbd>↵</kbd> {t("search.key.newTab")}
                </span>
                <span>
                  <kbd>esc</kbd> {q ? t("search.key.clear") : t("search.key.close")}
                </span>
              </div>
            </div>
          </div>,
          document.body,
        )}
    </>
  );
}

function Preview({ item, q }: { item: SearchItem | undefined; q: string }) {
  if (!item)
    return (
      <aside className="sp-preview empty">
        <p className="muted">{t("search.toPreview")}</p>
      </aside>
    );
  const meta = Object.entries(item.meta || {}).filter(([, v]) => v !== null && v !== undefined && v !== "");
  return (
    <aside className="sp-preview" aria-live="polite">
      {item.kind === "project" ? (
        <ProjectIcon slug={item.title} icon={item.icon} size={44} />
      ) : (
        <span className={`sp-ico big ico-${item.kind}`} aria-hidden="true" />
      )}
      <p className="sp-pkind">{kindLabel(item.kind)}</p>
      <h3>{mark(item.title, q)}</h3>
      {item.subtitle && <p className="sp-psub">{mark(item.subtitle, q)}</p>}
      {item.snippet && <p className="sp-snip">{mark(item.snippet, q)}</p>}
      {(meta.length > 0 || item.at) && (
        <dl>
          {item.at ? (
            <>
              <dt>{t("search.updated")}</dt>
              <dd>{t("common.ago", { ago: ago(item.at) })}</dd>
            </>
          ) : null}
          {meta.map(([k, v]) => (
            <Fragment key={k}>
              <dt>{k.replace(/_/g, " ")}</dt>
              <dd>{typeof v === "boolean" ? (v ? t("common.yes") : t("common.no")) : String(v)}</dd>
            </Fragment>
          ))}
        </dl>
      )}
      <p className="sp-open">
        <kbd>↵</kbd> {item.kind === "command" ? t("search.cmd.run") : item.href}
      </p>
    </aside>
  );
}
