// The git host cards: one per provider of GET /api/settings/git-hosts — connected (login · server ·
// token hint · since · the collector's last run · Test · Disconnect, confirmed in the page) or a token to paste (and,
// for Gitea, the server URL) + Connect; GitLab the same card, disabled, "coming soon". GitHub and Gitea connect at once. Rendered by Settings → Git hosts and the /hello wizard's Git host step.
// The token lives only in this component's state until the POST, and is cleared whatever the answer.
import { useState, type FormEvent } from "react";
import { Link } from "react-router-dom";
import { ApiError, apiDelete, apiPost, invalidate, useResource } from "../api";
import { at } from "../lib/format";
import {
  GIT_HOSTS_KEY,
  GIT_HOSTS_PATH,
  cardState,
  connectionOf,
  collectorLine,
  connectRefusal,
  failure,
  offParts,
  testedLine,
  type GitHostConnection,
  type GitHostProvider,
  type GitHostsData,
  type GitHostTest,
} from "../lib/gitHosts";
import { ErrorState, Loading, RefreshError } from "./States";
import { t, tx } from "../i18n/settings";

// every read that depends on the connection
const DEPENDENT = [GIT_HOSTS_KEY, "/api/today", "/api/github", "/api/setup"];

type Failure = { key: string; text: string; mayApply: boolean };

export type CardProps = {
  provider: GitHostProvider;
  data: GitHostsData;
  token: string;
  onToken: (v: string) => void;
  serverUrl: string;
  onServerUrl: (v: string) => void;
  busy: boolean;
  failed: Failure | null;
  confirming: boolean;
  onConnect: () => void;
  onAskDisconnect: () => void;
  onDisconnect: () => void;
  onCancel: () => void;
  onReload: () => void;
  // Test connection: the stored token asked again (POST …/test); its answer, or null before any test
  onTest: () => void;
  tested: string | null;
  now?: number;
};

export function ProviderCard(p: CardProps) {
  const { provider, data } = p;
  const state = cardState(provider, data.connections);
  const current = connectionOf(data.connections, provider.key);
  const id = `gith-${provider.key}`;
  const failed = p.failed && p.failed.key === provider.key ? p.failed : null;
  return (
    <section className={`card gith-host ${state}`} aria-labelledby={`${id}-h`}>
      <div className="gith-host-head">
        <h2 id={`${id}-h`}>{provider.label}</h2>
        {state === "connected" && <span className="gith-badge ok">{t("gitHosts.connected")}</span>}
        {state === "open" && <span className="gith-badge">{t("gitHosts.notConnected")}</span>}
        {state === "soon" && <span className="gith-badge soon">{provider.note ?? t("gitHosts.comingSoon")}</span>}
      </div>
      {state === "connected" && current && (
        <Connected
          current={current}
          data={data}
          busy={p.busy}
          confirming={p.confirming}
          onAsk={p.onAskDisconnect}
          onDisconnect={p.onDisconnect}
          onCancel={p.onCancel}
          onTest={p.onTest}
          tested={p.tested}
          now={p.now}
        />
      )}
      {state !== "connected" && (
        <TokenForm
          id={id}
          provider={provider}
          disabled={state === "soon"}
          token={state === "soon" ? "" : p.token}
          onToken={p.onToken}
          serverUrl={provider.server ? p.serverUrl : null}
          onServerUrl={p.onServerUrl}
          refusal={
            state === "soon"
              ? (provider.note ?? t("gitHosts.comingSoon"))
              : connectRefusal(p.token, p.busy, provider.server ? p.serverUrl : null)
          }
          busy={p.busy}
          onConnect={p.onConnect}
        />
      )}
      {failed && (
        <div className="gith-fail" role="alert">
          <span>{failed.text}</span>
          {failed.mayApply && (
            <>
              <span>{t("gitHosts.mayApply")}</span>
              <button type="button" className="btn small" onClick={p.onReload}>
                {t("common.reload")}
              </button>
            </>
          )}
        </div>
      )}
    </section>
  );
}

function Connected({
  current,
  data,
  busy,
  confirming,
  onAsk,
  onDisconnect,
  onCancel,
  onTest,
  tested,
  now,
}: {
  current: GitHostConnection;
  data: GitHostsData;
  busy: boolean;
  confirming: boolean;
  onAsk: () => void;
  onDisconnect: () => void;
  onCancel: () => void;
  onTest: () => void;
  tested: string | null;
  now?: number;
}) {
  const col = collectorLine(data.collector, now);
  return (
    <>
      <dl className="gith-facts">
        {current.base_url && (
          <>
            <dt>{t("gitHosts.server")}</dt>
            <dd className="mono">{current.base_url}</dd>
          </>
        )}
        <dt>{t("gitHosts.login")}</dt>
        <dd>{tx("gitHosts.connectedAs", { login: <b>{current.login}</b> })}</dd>
        <dt>{t("gitHosts.token")}</dt>
        <dd className="mono">{current.token_hint}</dd>
        <dt>{t("gitHosts.since")}</dt>
        <dd>
          {at(current.at)} · {current.author}
        </dd>
        {current.provider === "github" && (
          <>
            <dt>{t("gitHosts.collector")}</dt>
            <dd className={`gith-${col.tone}`}>{col.text}</dd>
          </>
        )}
      </dl>
      <div className="gith-bar">
        {confirming ? (
          <>
            <span className="gith-warn" role="status">
              {t("gitHosts.confirm", { host: current.label })}
            </span>
            <button type="button" className="btn gith-danger" aria-disabled={busy || undefined} onClick={onDisconnect}>
              {busy ? t("gitHosts.disconnecting") : t("gitHosts.disconnect")}
            </button>
            <button type="button" className="btn" aria-disabled={busy || undefined} onClick={onCancel}>
              {t("common.cancel")}
            </button>
          </>
        ) : (
          <>
            <button type="button" className="btn" aria-disabled={busy || undefined} onClick={onTest}>
              {busy ? t("gitHosts.testing") : t("gitHosts.test")}
            </button>
            <button type="button" className="btn" onClick={onAsk}>
              {t("gitHosts.disconnect")}
            </button>
          </>
        )}
      </div>
      {tested && (
        <p className="gith-ok" role="status">
          {tested}
        </p>
      )}
    </>
  );
}

function TokenForm({
  id,
  provider,
  disabled,
  token,
  onToken,
  serverUrl,
  onServerUrl,
  refusal,
  busy,
  onConnect,
}: {
  id: string;
  provider: GitHostProvider;
  disabled: boolean;
  token: string;
  onToken: (v: string) => void;
  serverUrl: string | null; // null = a provider with no server of its own (GitHub)
  onServerUrl: (v: string) => void;
  refusal: string | null;
  busy: boolean;
  onConnect: () => void;
}) {
  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (!refusal) onConnect();
  };
  return (
    <form className="gith-form" onSubmit={submit} noValidate>
      {serverUrl !== null && (
        <>
          <label htmlFor={`${id}-url`}>{t("gitHosts.serverUrl", { host: provider.label })}</label>
          <input
            id={`${id}-url`}
            type="url"
            value={serverUrl}
            onChange={(e) => onServerUrl(e.target.value)}
            readOnly={busy}
            autoComplete="off"
            spellCheck={false}
          />
        </>
      )}
      <label htmlFor={`${id}-token`}>{t("gitHosts.tokenLabel", { host: provider.label })}</label>
      <input
        id={`${id}-token`}
        type="password"
        value={token}
        onChange={(e) => onToken(e.target.value)}
        disabled={disabled}
        readOnly={busy}
        autoComplete="off"
        spellCheck={false}
        aria-describedby={`${id}-hint ${id}-why`}
      />
      <p className="gith-hint" id={`${id}-hint`}>
        {serverUrl !== null
          ? t("gitHosts.hintServer", { host: provider.label })
          : tx("gitHosts.hint", { command: <code>gh auth token</code> })}
      </p>
      <div className="gith-bar">
        {disabled ? (
          <button type="button" className="btn primary" disabled>
            {t("gitHosts.connect")}
          </button>
        ) : (
          // aria-disabled, not disabled: Connect stays in the Tab order and says why it is off
          <button type="submit" className="btn primary" aria-disabled={!!refusal || undefined}>
            {busy ? t("gitHosts.connecting") : t("gitHosts.connect")}
          </button>
        )}
        <span className="gith-why muted" id={`${id}-why`} aria-live="polite">
          {refusal ?? ""}
        </span>
      </div>
    </form>
  );
}

// the loaded cards: GET /api/settings/git-hosts, Connect = POST {provider, token}, Disconnect = DELETE
export function GitHosts() {
  const { data, error, loading, reload } = useResource<GitHostsData>(GIT_HOSTS_KEY);
  const [tokens, setTokens] = useState<Record<string, string>>({});
  const [urls, setUrls] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState<Failure | null>(null);
  const [confirming, setConfirming] = useState<string | null>(null); // the provider whose Disconnect is asked
  const [tested, setTested] = useState<{ key: string; text: string } | null>(null);

  if (loading) return <Loading what={t("gitHosts.what")} />;
  if (error && !data) return <ErrorState error={error} what={t("gitHosts.what")} retry={reload} />;
  if (!data) return null;

  const fail = (key: string, e: unknown) => {
    const f = e instanceof ApiError ? failure(e.status, e.message) : failure(0, String(e));
    setFailed({ key, ...f });
  };
  const done = () => DEPENDENT.forEach((k) => invalidate(k));

  const connect = async (p: GitHostProvider) => {
    const key = p.key;
    const token = tokens[key] ?? "";
    const baseUrl = p.server ? (urls[key] ?? "").trim() : null;
    if (busy || connectRefusal(token, busy, baseUrl)) return;
    setBusy(true);
    setFailed(null);
    setTokens((t) => ({ ...t, [key]: "" })); // never kept past the save, whatever the answer
    try {
      await apiPost(GIT_HOSTS_KEY, { provider: key, token, ...(baseUrl === null ? {} : { base_url: baseUrl }) });
      done();
    } catch (e) {
      fail(key, e);
    } finally {
      setBusy(false);
    }
  };
  const test = async (key: string, label: string) => {
    if (busy) return;
    setBusy(true);
    setFailed(null);
    setTested(null);
    try {
      setTested({ key, text: testedLine(await apiPost<GitHostTest>(`${GIT_HOSTS_KEY}/${key}/test`, {}), label) });
    } catch (e) {
      fail(key, e);
    } finally {
      setBusy(false);
    }
  };
  const disconnect = async (key: string) => {
    if (busy) return;
    setBusy(true);
    setFailed(null);
    try {
      await apiDelete(`${GIT_HOSTS_KEY}/${key}`);
      setConfirming(null);
      done();
    } catch (e) {
      fail(key, e);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="gith-hosts">
      {error && <RefreshError error={error} retry={reload} />}
      {data.providers.map((p) => (
        <ProviderCard
          key={p.key}
          provider={p}
          data={data}
          token={tokens[p.key] ?? ""}
          onToken={(v) => {
            setTokens((t) => ({ ...t, [p.key]: v }));
            setFailed(null);
          }}
          busy={busy}
          failed={failed}
          serverUrl={urls[p.key] ?? ""}
          onServerUrl={(v) => {
            setUrls((u) => ({ ...u, [p.key]: v }));
            setFailed(null);
          }}
          confirming={confirming === p.key}
          onConnect={() => void connect(p)}
          onAskDisconnect={() => {
            setConfirming(p.key);
            setFailed(null);
          }}
          onDisconnect={() => void disconnect(p.key)}
          onTest={() => void test(p.key, p.label)}
          tested={tested?.key === p.key ? tested.text : null}
          onCancel={() => setConfirming(null)}
          onReload={() => {
            setFailed(null);
            done();
          }}
        />
      ))}
    </div>
  );
}

// "GitHub not connected — Settings → Git hosts" with its last part linking to the page (Today, /github)
export function GitHostOff({ text, className = "muted" }: { text: string; className?: string }) {
  const { lead, link } = offParts(text);
  return (
    <p className={`gith-off ${className}`}>
      <i className="dot" /> {lead}
      <Link to={GIT_HOSTS_PATH}>{link}</Link>
    </p>
  );
}
