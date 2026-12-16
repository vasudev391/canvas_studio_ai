/** A reference screen (blue) with a new screen traced over it (orange-red), drawn in once. */
export function TraceIllustration() {
  const ref = [
    [10, 20, 210, 460, 20],
    [26, 56, 178, 90, 8],
    [26, 160, 178, 120, 8],
    [26, 420, 178, 34, 6],
  ];
  const traced = [
    [230, 50, 210, 460, 20],
    [246, 86, 178, 90, 8],
    [246, 190, 85, 120, 8],
    [339, 190, 85, 120, 8],
    [246, 450, 178, 34, 6],
  ];
  return (
    <svg viewBox="0 0 460 520" className="h-auto w-[min(460px,80%)]" fill="none">
      {ref.map(([x, y, w, h, r], i) => (
        <rect key={i} x={x} y={y} width={w} height={h} rx={r} stroke="var(--reference)" strokeOpacity={0.55} strokeWidth={1.2} />
      ))}
      {traced.map(([x, y, w, h, r], i) => (
        <rect key={i} x={x} y={y} width={w} height={h} rx={r} stroke="var(--accent)" strokeWidth={1.4} pathLength={1} className="trace-in" />
      ))}
      <text x={10} y={11} className="fill-reference font-mono text-[11px]">◆ reference</text>
      <text x={230} y={41} className="fill-accent font-mono text-[11px]">◇ traced · new screen</text>
    </svg>
  );
}
