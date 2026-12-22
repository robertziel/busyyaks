// "Export": three rows (by group · activity · over time) × CSV / XLSX / JSON. The file is fetched and saved under the
// server's name, so a refusal is shown in words instead of being saved as a file. Escape closes and gives the focus back;
// Tab and the arrows move among the buttons.
import { useEffect, useRef, useState, type KeyboardEvent, type ReactNode } from "react";
import { apiFile } from "../../api";
import { EXPORTS, exportUrl, filenameOf, FORMATS, gridStep, type Filters, type ExportWhat } from "../../lib/agentUsage";
import { t } from "../../i18n/settings";

async function save(url: string): Promise<void> {
  const { blob, headers } = await apiFile(url);
  const name = filenameOf(headers.get("Content-Disposition"));
  if (!name) throw new Error(t("usage.exportNoName"));
  const href = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = href;
  a.download = name;
  a.click();
  URL.revokeObjectURL(href);
}

// `children` stand beside the button; a refusal is a line of its own after the pair, in the flow: it covers nothing
export function ExportMenu({ f, children }: { f: Filters; children?: ReactNode }) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const box = useRef<HTMLDivElement>(null);
  const btn = useRef<HTMLButtonElement>(null);
  const items = () => [...(box.current?.querySelectorAll<HTMLButtonElement>(".us-export-panel button") ?? [])];

  useEffect(() => {
    if (!open) return;
    items()[0]?.focus();
    const onDown = (e: PointerEvent) => {
      if (!box.current?.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener("pointerdown", onDown);
    return () => document.removeEventListener("pointerdown", onDown);
  }, [open]);

  const close = () => {
    setOpen(false);
    btn.current?.focus();
  };
  const onKey = (e: KeyboardEvent) => {
    if (!open) return;
    if (e.key === "Escape") {
      e.preventDefault();
      close();
      return;
    }
    const all = items();
    const to = gridStep(
      all.findIndex((b) => b === document.activeElement),
      e.key,
      FORMATS.length,
      all.length,
    );
    if (to === null) return;
    e.preventDefault();
    all[to]?.focus();
  };
  const run = async (what: ExportWhat, format: (typeof FORMATS)[number]) => {
    close();
    setError(null);
    setBusy(true);
    try {
      await save(exportUrl(f, what, format));
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };
  const rowName = (what: ExportWhat) => {
    if (what === "groups") return t("usage.exportBy", { group: t(`usage.group.${f.group}`) });
    return what === "activity" ? t("usage.exportActivity") : t("usage.exportSeries");
  };

  return (
    <>
      <div className="us-actions">
        <div
          className="us-export"
          ref={box}
          onKeyDown={onKey}
          onBlur={(e) => {
            if (e.relatedTarget && !box.current?.contains(e.relatedTarget)) setOpen(false);
          }}
        >
          <button
            ref={btn}
            type="button"
            className="btn small"
            aria-expanded={open}
            // not `disabled`: that would drop the focus close() has just given back
            aria-disabled={busy || undefined}
            onClick={() => {
              if (!busy) setOpen(!open);
            }}
          >
            {busy ? t("usage.exporting") : t("usage.export")}
          </button>
          {open && (
            <div className="us-export-panel" role="group" aria-label={t("usage.exportLabel")}>
              {EXPORTS.map((what) => (
                <div key={what} className="us-export-row" role="group" aria-label={rowName(what)}>
                  <span>{rowName(what)}</span>
                  {FORMATS.map((format) => (
                    <button
                      key={format}
                      type="button"
                      className="btn small"
                      aria-label={`${rowName(what)} ${format.toUpperCase()}`}
                      onClick={() => void run(what, format)}
                    >
                      {format.toUpperCase()}
                    </button>
                  ))}
                </div>
              ))}
            </div>
          )}
        </div>
        {children}
      </div>
      {error !== null && (
        <p className="us-invalid us-export-error" role="alert">
          {t("usage.exportFailed", { error })}
        </p>
      )}
    </>
  );
}
