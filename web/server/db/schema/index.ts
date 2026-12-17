/**
 * The tables of the database this server uses: PostgreSQL by default, MySQL when
 * DATABASE_URL starts with mysql://. Both schemas define the same tables and columns.
 *
 * The server code is typed against the MySQL tables; at run time they are the active
 * database's tables. The few query shapes that differ between the two go through
 * ../dialect.ts.
 */
import * as my from "./mysql";
import * as pg from "./pg";

export type Dialect = "postgres" | "mysql";

export const dialectOf = (url: string | undefined): Dialect => (/^mysql:\/\//.test(url ?? "") ? "mysql" : "postgres");

/** Chosen once, when the server starts. */
export const DIALECT: Dialect = dialectOf(process.env.DATABASE_URL);

const active = (DIALECT === "mysql" ? my : pg) as unknown as typeof my;

export const users = active.users;
export const refreshTokens = active.refreshTokens;
export const loginEvents = active.loginEvents;
export const usagePlans = active.usagePlans;
export const userLimits = active.userLimits;
export const usageTopups = active.usageTopups;
export const usageEvents = active.usageEvents;
export const projects = active.projects;
export const designProfiles = active.designProfiles;
export const styles = active.styles;
export const kits = active.kits;
export const kitVersions = active.kitVersions;
export const chats = active.chats;
export const messages = active.messages;
export const attachments = active.attachments;
export const revisions = active.revisions;
export const llmProviders = active.llmProviders;
export const auditLogs = active.auditLogs;
export const appSettings = active.appSettings;
export const emailOutbox = active.emailOutbox;
export const passwordResets = active.passwordResets;
export const chatShares = active.chatShares;
export const comments = active.comments;

export type User = my.User;
export type Revision = my.Revision;
export type Chat = my.Chat;
export type Kit = my.Kit;
export type KitVersion = my.KitVersion;
