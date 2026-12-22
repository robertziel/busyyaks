// The window switch: the five presets, or two UTC days (applied as soon as both make a range the server takes).
import { useState } from "react";
import { rangeFault, WINDOWS, type Filters } from "../../lib/agentUsage";
import { t } from "../../i18n/settings";
import { Segmented } from "./Segmented";
import { windowLabel } from "./words";

function Range({ f, onChange }: { f: Filters; onChange: (next: Partial<Filters>) => void }) {
  const url = `${f.from}|${f.to}`;
  const [draft, setDraft] = useState({ url, from: f.from, to: f.to });
  // the fields follow the URL when it moves (Back, a zoom), and hold what is picked until it is a range
  const shown = draft.url === url ? draft : { url, from: f.from, to: f.to };
  const bad = shown.from !== "" && shown.to !== "" && rangeFault(shown.from, shown.to) !== null;
  const pick = (next: { from?: string; to?: string }) => {
    const d = { ...shown, ...next };
    setDraft(d);
    if (rangeFault(d.from, d.to) === null) onChange({ from: d.from, to: d.to });
  };
  const field = (key: "from" | "to", label: string) => (
    <label className="us-date">
      <span>{label}</span>
      <input
        type="date"
        value={shown[key]}
        onChange={(e) => pick({ [key]: e.target.value })}
        aria-invalid={bad}
        aria-describedby={bad ? "us-range-bad" : undefined}
      />
    </label>
  );
  return (
    <div className="us-range">
      {field("from", t("usage.from"))}
      {field("to", t("usage.to"))}
      {bad && (
        <span id="us-range-bad" className="us-invalid" role="alert">
          {t("usage.rangeBad")}
        </span>
      )}
    </div>
  );
}

export function Windows({ f, onChange }: { f: Filters; onChange: (next: Partial<Filters>) => void }) {
  const [open, setOpen] = useState(false);
  const custom = open || f.from !== "";
  return (
    <div className="us-ctl">
      <span id="us-ctl-window" className="us-ctl-label">
        {t("usage.windowLabel")}
      </span>
      <Segmented value={custom ? "custom" : f.hours} labelledBy="us-ctl-window">
        {WINDOWS.map((h) => (
          <button
            key={h}
            type="button"
            aria-pressed={!custom && f.hours === h}
            onClick={() => {
              setOpen(false);
              onChange({ hours: h, from: "", to: "" });
            }}
          >
            {windowLabel(h)}
          </button>
        ))}
        <button type="button" aria-pressed={custom} onClick={() => setOpen(true)}>
          {t("usage.windowCustom")}
        </button>
      </Segmented>
      {custom && <Range f={f} onChange={onChange} />}
    </div>
  );
}
