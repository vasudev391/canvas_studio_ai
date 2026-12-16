/** Runs once when the Node server starts: schedules the background jobs. */
export async function register() {
  if (process.env.NEXT_RUNTIME !== "nodejs" || process.env.NEXT_PHASE === "phase-production-build") return;
  const minutes = Number(process.env.JOBS_INTERVAL_MINUTES ?? 5);
  if (!(minutes > 0)) return;
  const { getApp } = await import("./server/app");
  const { runJobs } = await import("./server/jobs");
  const tick = async () => {
    try {
      const { sent, removed } = await runJobs(await getApp());
      if (sent || removed) console.log(`[jobs] sent ${sent} email(s), removed ${removed} old row(s)`);
    } catch (err) {
      console.error("[jobs] failed:", err);
    }
  };
  setInterval(tick, minutes * 60_000).unref();
  setTimeout(tick, 10_000).unref();
}
