// The frame every route shares: frosted header (brand, segmented nav, agents toggle, settings cog), the page,
// the agents rail (a drawer below 1180px), the flash.
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { Link, NavigationType, NavLink, Outlet, useLocation, useNavigate, useNavigationType } from "react-router-dom";
import { CardPeek, type CardData } from "../vendor/agents_kanban";
import { ApiError, apiGet } from "../api";
import { nextShownWallpaper, nextSkin } from "../lib/appearance";
import { customizeState, enterCustomize } from "../lib/customize";
import { onAction, ROUTES, type ActionId } from "../lib/keymap";
import { useKeymap } from "../lib/useKeymap";
import { KeysHelp } from "./KeysHelp";
import { AppearanceBanner } from "./AppearanceBanner";
import { Agents, type AgentTotals } from "./Agents";
import { CustomizeSwitch, useFinishCustomize } from "./Customize";
import { ConnectionBadge, ConnectionBanner, useHealth } from "./Connection";
import { FlashView, useFlash } from "./Flash";
import { PageBoundary } from "./PageBoundary";
import { Search } from "./Search";
import { Settings } from "./Settings";
import { WaitingWidget } from "./Waiting";
import { t } from "../i18n/shell";

// a card's details on hover over any card mention on any page (data-card-id: chips, option buttons, the agents rail, the
// waiting list) — the engine's CardPeek, reading GET /api/cards/:id
const loadCard = (id: number) => apiGet<CardData>(`/api/cards/${id}`);

export function Layout() {
  const location = useLocation();
  const navType = useNavigationType();
  const { flash, setFlash } = useFlash();
  const [drawer, setDrawer] = useState(false);
  const [totals, setTotals] = useState<AgentTotals | null>(null);
  const top = useRef<HTMLElement>(null);
  const asideRef = useRef<HTMLElement>(null);
  const health = useHealth();
  const navigate = useNavigate();
  const keymap = useKeymap();
  const finishCustomize = useFinishCustomize();

  // the registry's actions this frame runs (lib/keymap): go to a page, the next skin, the next wallpaper, Customize — from the
  // keys or the palette; a save that fails is flashed with its reason
  useEffect(() => {
    const failed = (err: unknown) =>
      setFlash({
        ok: false,
        text: err instanceof ApiError ? `${err.status} · ${err.message}` : String(err),
        path: window.location.pathname,
      });
    const offs = (Object.keys(ROUTES) as ActionId[]).map((id) => onAction(id, () => void navigate(ROUTES[id]!)));
    offs.push(onAction("skin.next", () => void nextSkin().catch(failed)));
    offs.push(
      onAction("wallpaper.next", () => {
        const p = nextShownWallpaper();
        if (p) p.catch(failed);
        else setFlash({ ok: false, text: t("keys.noWallpapers"), path: window.location.pathname });
      }),
    );
    offs.push(
      onAction("customize", () => {
        const { page, editing } = customizeState();
        if (editing) void finishCustomize(true);
        else if (page) enterCustomize();
        else setFlash({ ok: false, text: t("customize.unavailable"), path: window.location.pathname });
      }),
    );
    return () => offs.forEach((off) => off());
  }, [navigate, setFlash, finishCustomize]);

  // the sticky toolbar / thead / rail offsets (CSS var --top-h) follow the header's real height
  useLayoutEffect(() => {
    const el = top.current;
    if (!el) return;
    const measure = () => document.documentElement.style.setProperty("--top-h", `${el.offsetHeight}px`);
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  // a flash belongs to the page it was raised for
  useEffect(() => {
    if (flash && flash.path !== location.pathname) setFlash(null);
  }, [location.pathname, flash, setFlash]);

  // new page → top (back/forward keep the browser's position); drawer closes
  useEffect(() => {
    if (navType === NavigationType.Push && !location.hash) window.scrollTo(0, 0);
  }, [location.pathname, location.hash, navType]);
  const page = `${location.pathname}${location.hash}\n${navType}`;
  const [shownPage, setShownPage] = useState(page);
  if (shownPage !== page) {
    setShownPage(page);
    setDrawer(false);
  }

  useEffect(() => {
    document.body.classList.toggle("agents-open", drawer);
    if (!drawer) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setDrawer(false);
    };
    const onDown = (e: PointerEvent) => {
      const t = e.target as HTMLElement;
      if (!asideRef.current?.contains(t) && !t.closest('[aria-controls="agents"]')) setDrawer(false);
    };
    document.addEventListener("keydown", onKey);
    document.addEventListener("pointerdown", onDown);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("pointerdown", onDown);
    };
  }, [drawer]);

  return (
    <>
      <header className="top" ref={top}>
        <div className="in">
          <Link className="brand" to="/" aria-label={t("brand")}>
            <img className="logo-light" src="/static/logo-light-animated.svg" alt="" />
            <img className="logo-dark" src="/static/logo-dark-animated.svg" alt="" />
          </Link>
          <nav>
            <NavLink to="/" end>
              {t("nav.today")}
            </NavLink>
            <NavLink to="/projects">{t("nav.projects")}</NavLink>
            <NavLink to="/reports">{t("nav.reports")}</NavLink>
            <NavLink to="/github">{t("nav.github")}</NavLink>
            <NavLink to="/session-boards">{t("nav.sessionBoards")}</NavLink>
          </nav>
          <Search />
          <span className="spacer" />
          <ConnectionBadge health={health} />
          <CustomizeSwitch />
          <button
            type="button"
            className="btn small agents-toggle"
            aria-expanded={drawer}
            aria-controls="agents"
            onClick={() => setDrawer((d) => !d)}
          >
            {t("layout.agents")} <b>{totals?.busy ?? "·"}</b>
            {totals && totals.blocked > 0 && (
              <b className="ag-need" title={t("layout.blockedTitle")}>
                {totals.blocked}
              </b>
            )}
            {totals && totals.review > 0 && (
              <b className="ag-rev-n" title={t("layout.reviewTitle")}>
                {totals.review}
              </b>
            )}
          </button>
          <div data-auth-launcher />
          <Settings />
        </div>
      </header>
      <ConnectionBanner health={health} />
      <div className="shell">
        <main className="wrap">
          <AppearanceBanner />
          {flash && <FlashView flash={flash} onClose={() => setFlash(null)} />}
          <PageBoundary path={location.pathname}>
            <Outlet />
          </PageBoundary>
        </main>
        <aside className="agents" id="agents" aria-label={t("layout.agents")} ref={asideRef}>
          <Agents onTotals={setTotals} />
        </aside>
      </div>
      <WaitingWidget opener={{ totals, open: drawer, onToggle: () => setDrawer((d) => !d) }} />
      <CardPeek load={loadCard} />
      <KeysHelp keymap={keymap} />
    </>
  );
}
