import "server-only";
import { loadSettings, type Settings } from "./config";
import type { Ctx } from "./context";
import { openDatabase } from "./db/client";
import { stamp } from "./db/clock";
import { makeComplete, makeContext, makeProbe } from "./llm/client";
import { keySecret } from "./llm/secrets";
import { seed } from "./seed";

/** Builds a context: opens (and migrates) the database and seeds it. Used by the app and by tests. */
export async function createCtx(settings: Settings, now: () => Date = () => new Date()): Promise<Ctx & { close(): Promise<void> }> {
  const { db, close } = await openDatabase(settings.DATABASE_URL);
  const ctx: Ctx & { close(): Promise<void> } = {
    db,
    settings,
    now: () => stamp(now()),
    close,
    llm: makeComplete(keySecret(settings)),
    llmProbe: makeProbe(keySecret(settings)),
    llmContext: makeContext(keySecret(settings)),
  };
  await seed(ctx);
  return ctx;
}

const g = globalThis as unknown as { __njApp?: Promise<Ctx> };

/** The one context of this server process, created on first use. */
export function getApp(): Promise<Ctx> {
  g.__njApp ??= createCtx(loadSettings());
  return g.__njApp;
}

/** Tests put their own context here. */
export function setApp(ctx: Ctx | undefined): void {
  g.__njApp = ctx ? Promise.resolve(ctx) : undefined;
}
