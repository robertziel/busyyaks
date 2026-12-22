// The filter bar: the faceted dropdowns ("not attributed" where the window has such rows), the card field with the
// window's cards to pick from, the card's "not attributed" toggle and the session chip.
import { useState } from "react";
import { Select } from "../Select";
import {
  cardText,
  clearKey,
  cleared,
  filterOfKey,
  filtered,
  keyChosen,
  NONE,
  selectChange,
  selectValue,
  shortId,
  type Filters,
  type Summary,
} from "../../lib/agentUsage";
import { t } from "../../i18n/settings";
import { keyText } from "./words";

const CARD = /^[1-9]\d{0,9}$/;
type Dim = "type" | "project" | "column" | "model";

function Dropdown({
  f,
  s,
  dim,
  label,
  onChange,
}: {
  f: Filters;
  s: Summary | undefined;
  dim: Dim;
  label: string;
  onChange: (next: Partial<Filters>) => void;
}) {
  const present = s?.filters[`${dim}s`] ?? [];
  const chosen = f[dim];
  // the values the window holds, and the one chosen even when the window no longer holds it
  const values = chosen && !present.includes(chosen) ? [chosen, ...present] : present;
  const value = selectValue(f, dim);
  const none = dim !== "model" && (value === NONE || !!s?.filters.none.includes(dim));
  return (
    <div className="us-field">
      <span id={`us-f-${dim}`}>{label}</span>
      <Select
        ariaLabelledBy={`us-f-${dim}`}
        value={value}
        onChange={(v) => onChange(selectChange(f, dim, v))}
        options={[
          { value: "", label: t("usage.filterAll") },
          ...(none ? [{ value: NONE, label: t("usage.noKey") }] : []),
          ...values.map((v) => ({ value: v, label: dim === "type" ? keyText("type", v) : v })),
        ]}
      />
    </div>
  );
}

function CardField({
  f,
  s,
  onChange,
}: {
  f: Filters;
  s: Summary | undefined;
  onChange: (next: Partial<Filters>) => void;
}) {
  const [card, setCard] = useState<{ from: string; text: string }>({ from: f.card, text: f.card });
  // the field follows the URL when it moves (a link, Clear filters), and holds what is typed until it is applied
  const text = card.from === f.card ? card.text : f.card;
  const bad = text.trim() !== "" && !CARD.test(text.trim());
  const apply = (raw: string) => {
    const v = raw.trim();
    if (v === f.card) return;
    if (v !== "" && !CARD.test(v)) return;
    onChange(v ? (filterOfKey(f, "card", v) ?? {}) : { card: "" });
  };
  const notAttributed = keyChosen(f, "card", null);
  return (
    <>
      <label>
        <span>{t("usage.filterCard")}</span>
        <input
          inputMode="numeric"
          autoComplete="off"
          list="us-cards"
          placeholder={t("usage.cardPlaceholder")}
          value={text}
          onChange={(e) => setCard({ from: f.card, text: e.target.value })}
          onBlur={() => apply(text)}
          onKeyDown={(e) => {
            if (e.key === "Enter") apply(text);
          }}
          aria-invalid={bad}
          aria-describedby={bad ? "us-card-bad" : undefined}
        />
        <datalist id="us-cards">
          {s?.filters.cards.map((c) => (
            <option key={c.id} value={c.id} label={cardText(c.id, c.title)} />
          ))}
        </datalist>
        {bad && (
          <span id="us-card-bad" className="us-invalid" role="alert">
            {t("usage.cardInvalid")}
          </span>
        )}
      </label>
      {(notAttributed || s?.filters.none.includes("card")) && (
        <button
          type="button"
          className="btn small us-toggle"
          aria-pressed={notAttributed}
          onClick={() => onChange(notAttributed ? clearKey(f, "card") : (filterOfKey(f, "card", null) ?? {}))}
        >
          {t("usage.filterNoCard")}
        </button>
      )}
    </>
  );
}

export function FilterBar({
  f,
  s,
  sessionName,
  onChange,
}: {
  f: Filters;
  s: Summary | undefined;
  sessionName: string | null;
  onChange: (next: Partial<Filters>) => void;
}) {
  const name = sessionName ?? shortId(f.session);
  return (
    <form className="us-filters" onSubmit={(e) => e.preventDefault()}>
      <Dropdown f={f} s={s} dim="type" label={t("usage.filterType")} onChange={onChange} />
      <Dropdown f={f} s={s} dim="project" label={t("usage.filterProject")} onChange={onChange} />
      <Dropdown f={f} s={s} dim="column" label={t("usage.filterColumn")} onChange={onChange} />
      <Dropdown f={f} s={s} dim="model" label={t("usage.filterModel")} onChange={onChange} />
      <CardField f={f} s={s} onChange={onChange} />
      {f.session && (
        <button
          type="button"
          className="btn small us-chipbtn"
          title={f.session}
          aria-label={t("usage.removeFilter", { name: t("usage.filterSession", { name }) })}
          onClick={() => onChange({ session: "" })}
        >
          {t("usage.filterSession", { name })} <span aria-hidden="true">×</span>
        </button>
      )}
      {filtered(f) && (
        <button type="button" className="btn small" onClick={() => onChange(cleared(f))}>
          {t("usage.clearFilters")}
        </button>
      )}
    </form>
  );
}
