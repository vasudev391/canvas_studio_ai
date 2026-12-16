import type { Settings } from "./config";
import type { Db } from "./db/client";

/** What every server function gets: the database, the settings and a clock (tests move it). */
export interface Ctx {
  db: Db;
  settings: Settings;
  now(): Date;
}

/** Who is calling and from where, for audit and login records. */
export interface Caller {
  ip: string;
  userAgent: string;
}
