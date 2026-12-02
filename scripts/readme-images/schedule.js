// The played times of a terminal recording (play.js): [[at, text]] → { out: the same events with their played times, fast:
// [from, to, factor] of every stretch sped up }. A command's output that ran longer than longS is played in longS.
"use strict";

const DONE = /\x1b\]777;done;\d+\x07/g; // terminal.rb: a command ended (it can be split over two events)

// the indexes of the events in which a DONE marker ends
function ends(events) {
  const all = events.map(([, text]) => text).join("");
  const out = new Set();
  const starts = [];
  let at = 0;
  for (const [, text] of events) {
    starts.push(at);
    at += text.length;
  }
  for (const m of all.matchAll(DONE)) {
    const end = m.index + m[0].length - 1;
    let i = starts.findIndex((s, k) => end >= s && (k + 1 === starts.length || end < starts[k + 1]));
    out.add(i);
  }
  return out;
}

module.exports = function schedule(events, longS) {
  const stretches = []; // [first index, last index] between two prompts
  const done = ends(events);
  let from = 0;
  events.forEach((_, i) => {
    if (!done.has(i)) return;
    stretches.push([from, i]);
    from = i + 1;
  });
  if (from < events.length) stretches.push([from, events.length - 1]);
  const out = [];
  const fast = [];
  let t = 0;
  let prev = 0;
  for (const [a, b] of stretches) {
    // the typed line: up to the newline Enter echoes, always in real time
    let cut = a;
    while (cut < b && !/\r\n/.test(events[cut][1])) cut++;
    const factor = Math.max(1, (events[b][0] - events[cut][0]) / longS);
    for (let i = a; i <= b; i++) {
      t += (events[i][0] - prev) / (i > cut ? factor : 1);
      prev = events[i][0];
      out.push([t, events[i][1]]);
      if (i === cut && factor > 1) fast.push([t, t + longS, factor]);
    }
  }
  return { out, fast };
};
