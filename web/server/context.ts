import type { Settings } from "./config";
import type { Db } from "./db/client";
import type { LlmCall, LlmContext, LlmProbe } from "./llm/client";

/** What every server function gets: the database, the settings and a clock (tests move it). */
export interface Ctx {
  db: Db;
  settings: Settings;
  now(): Date;
  /** Calls the model; tests swap in a fake. */
  llm: LlmCall;
  llmProbe: LlmProbe;
  /** The model's context window; absent or null: unknown, so requests aren't measured. */
  llmContext?: LlmContext;
}

/** Who is calling and from where, for audit and login records. */
export interface Caller {
  ip: string;
  userAgent: string;
}
