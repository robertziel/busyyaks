// A page error that may run to many lines (a scan names every repo it could not read): a box of two lines at rest,
// the whole text behind a button — which is there only when the text does not fit, so a short error is the same box
// without one. Nothing is cut from the DOM: the text is all there (a screen reader and Find read it), only its box is
// clamped.
import { useLayoutEffect, useRef, useState } from "react";

export function LongError({ text, all, less }: { text: string; all: string; less: string }) {
  const [open, setOpen] = useState(false);
  const [long, setLong] = useState(false);
  const ref = useRef<HTMLParagraphElement>(null);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el || open) return;
    const measure = () => setLong(el.scrollHeight > el.clientHeight + 1);
    measure();
    const seen = new ResizeObserver(measure);
    seen.observe(el);
    return () => seen.disconnect();
  }, [text, open]);
  return (
    <div className={open ? "long-err open" : "long-err"}>
      <p ref={ref} className="err">
        {text}
      </p>
      {(long || open) && (
        <button type="button" className="btn small" aria-expanded={open} onClick={() => setOpen(!open)}>
          {open ? less : all}
        </button>
      )}
    </div>
  );
}
