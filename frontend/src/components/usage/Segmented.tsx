// A segmented control. On a phone it scrolls sideways inside its own box: the pressed button is brought into it when the
// view opens and when the choice changes — by the box's own scroll, the page never moves.
import { useLayoutEffect, useRef, type ReactNode } from "react";
import { scrollToShow } from "../../lib/agentUsage";

export function Segmented({
  value,
  label,
  labelledBy,
  children,
}: {
  value: string | number;
  label?: string;
  labelledBy?: string;
  children: ReactNode;
}) {
  const box = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const el = box.current!;
    const pressed = el.querySelector('[aria-pressed="true"]');
    if (!pressed) return;
    const item = pressed.getBoundingClientRect();
    const left = item.left - el.getBoundingClientRect().left + el.scrollLeft;
    el.scrollLeft = scrollToShow(el, { left, width: item.width });
  }, [value]);
  return (
    <div className="us-seg-ctl" role="group" aria-label={label} aria-labelledby={labelledBy} ref={box}>
      {children}
    </div>
  );
}
