// Acknowledge (card #907): one click on a card waiting in a gate — it keeps its column and stops counting as waiting for
// the operator until something new happens. The one button of the Waiting sheet, the Agents row and the Needs-you card.
// Disabled while in flight; a refusal shows the server's words in place. After success `onDone` refetches the list.
import { useState } from "react";
import { invalidate } from "../api";
import { sendAcknowledge } from "../lib/acknowledge";
import { t } from "../i18n/shell";

export function AcknowledgeButton({
  id,
  onDone,
  className = "",
}: {
  id: number;
  onDone?: () => void;
  className?: string;
}) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const press = async () => {
    setBusy(true);
    setErr(null);
    const refusal = await sendAcknowledge(id);
    setBusy(false);
    if (refusal) {
      setErr(refusal);
      return;
    }
    invalidate("/api/agents");
    onDone?.();
  };
  return (
    <span className={`ack ${className}`.trim()}>
      <button
        type="button"
        className="btn small ack-btn"
        disabled={busy}
        title={t("ack.title")}
        aria-label={t("ack.label", { id })}
        onClick={() => void press()}
      >
        {t("ack.button")}
      </button>
      {err && (
        <span className="ack-err" role="alert">
          {err}
        </span>
      )}
    </span>
  );
}
