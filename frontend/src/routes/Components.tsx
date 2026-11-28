// The live gallery of report components: each tl:* example rendered (server-side) beside its source.
import { useResource } from "../api";
import { Html } from "../components/Html";
import { ErrorState, Loading } from "../components/States";
import { useTitle } from "../lib/title";
import type { ComponentsData } from "../types";
import { t, tx } from "../i18n/today";

export function Components() {
  useTitle(t("gallery.title"));
  const { data, error, loading, reload } = useResource<ComponentsData>("/api/reports/components");
  if (loading) return <Loading what={t("gallery.loading")} />;
  if (error && !data) return <ErrorState error={error} what={t("gallery.loading")} retry={reload} />;
  if (!data) return null;
  return (
    <>
      <h1>{t("gallery.heading", { n: data.components.length })}</h1>
      <p className="muted">
        {tx("gallery.intro", {
          fence: <code>```tl:&lt;name&gt;</code>,
          tokens: (
            <>
              <code>repo:slug</code> <code>ok:</code> <code>warn:</code> <code>bad:</code> <code>info:</code>
            </>
          ),
          tool: <code>report_components</code>,
        })}
      </p>
      <nav className="gallery-intro" aria-label={t("gallery.nav")}>
        {data.components.map((c) => (
          <a key={c.name} href={`#tl-${c.name}`}>
            {t("gallery.tl", { name: c.name })}
          </a>
        ))}
      </nav>
      <section className="card gallery-item">
        <div>
          <h3>{t("gallery.inline")}</h3>
          <p className="schema">{t("gallery.inlineSchema")}</p>
          <Html html={data.inline.html} />
        </div>
        <pre>{data.inline.source}</pre>
      </section>
      {data.components.map((c) => (
        <section className="card gallery-item" id={`tl-${c.name}`} key={c.name}>
          <div>
            <h3>{t("gallery.tl", { name: c.name })}</h3>
            <p className="schema">
              <b>{c.summary}</b> · {c.schema}
            </p>
            <Html html={c.html} />
          </div>
          <pre>{c.source}</pre>
        </section>
      ))}
    </>
  );
}
