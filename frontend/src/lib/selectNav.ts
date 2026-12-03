// The keyboard of the app's one dropdown (components/Select.tsx, card 747): disabled options are shown, never landed
// on or chosen; group headers are drawn where an option's group changes.
type Opt = { label: string; value: string; disabled?: boolean; group?: string };

const enabled = (o: Opt | undefined) => !!o && !o.disabled;

// the first enabled option from the top (dir 1) or the bottom (dir -1); -1 = none
export function firstEnabled(options: Opt[], dir: 1 | -1): number {
  const n = options.length;
  for (let k = 0; k < n; k++) {
    const i = dir === 1 ? k : n - 1 - k;
    if (enabled(options[i])) return i;
  }
  return -1;
}

// the next enabled option from `from` in `dir`; stays put at an end
export function step(options: Opt[], from: number, dir: 1 | -1): number {
  for (let i = from + dir; i >= 0 && i < options.length; i += dir) if (enabled(options[i])) return i;
  return from;
}

// where the menu opens: the chosen option when it can be chosen, else the first that can
export function openAt(options: Opt[], value: string): number {
  const i = options.findIndex((o) => o.value === value);
  return enabled(options[i]) ? i : firstEnabled(options, 1);
}

// the next enabled option after `active` whose label starts with `needle` (wrapping); -1 = none
export function typeahead(options: Opt[], active: number, needle: string): number {
  const n = options.length;
  for (let k = 0; k < n; k++) {
    const i = (active + 1 + k) % n;
    const o = options[i]!;
    if (enabled(o) && o.label.trim().toLowerCase().startsWith(needle)) return i;
  }
  return -1;
}

// the menu's scrollTop that shows an option (its top / height inside the menu), scrolling as little as possible
export function menuScroll(item: { top: number; height: number }, scrollTop: number, viewHeight: number): number {
  if (item.top < scrollTop) return item.top;
  if (item.top + item.height > scrollTop + viewHeight) return item.top + item.height - viewHeight;
  return scrollTop;
}

// per option: the group header drawn above it (null = none)
export function groupStarts(options: Opt[]): (string | null)[] {
  return options.map((o, i) => (o.group && o.group !== options[i - 1]?.group ? o.group : null));
}
