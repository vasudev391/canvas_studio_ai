/**
 * Test harness: a fresh database per test, and a small client that sends
 * requests straight to the app/api route handlers (no server, no network), with a
 * cookie jar. Mirrors the FastAPI tests' conftest.
 */
import mysql from "mysql2/promise";
import { createCtx, setApp } from "@/server/app";
import { loadSettings } from "@/server/config";
import type { Ctx } from "@/server/context";

export const ADMIN_EMAIL = "johndeo@gmail.com";
export const USER_EMAIL = "catdeo@gmail.com";
export const ADMIN_PW = "Test-Admin-Pass1!";
export const USER_PW = "Test-User-Pass1!";

/**
 * Tests run on embedded PostgreSQL (a fresh one in memory per test) by default.
 * `npm run test:mysql` runs them on a MySQL 8 server instead: each worker gets its own
 * database, emptied before every test. Its default matches docker-compose; set MYSQL_TEST_URL otherwise.
 */
const ON_MYSQL = process.env.TEST_DB === "mysql";
const SERVER_URL = process.env.MYSQL_TEST_URL ?? "mysql://nj:nj-local-dev@127.0.0.1:3306/?allowPublicKeyRetrieval=true";

function withDatabase(server: string, name: string): string {
  const u = new URL(server);
  u.pathname = `/${name}`;
  return u.toString();
}

export const TEST_DATABASE_URL = !ON_MYSQL ? "" : withDatabase(SERVER_URL, `nj_test_${process.env.VITEST_POOL_ID ?? "0"}`);

/** Creates the worker's database if needed and deletes every row (the tables stay). */
export async function emptyDatabase(url = TEST_DATABASE_URL): Promise<void> {
  const name = new URL(url).pathname.slice(1);
  const conn = await mysql.createConnection({ uri: withDatabase(url, "") });
  try {
    await conn.query(`CREATE DATABASE IF NOT EXISTS \`${name}\``);
    await conn.query(`USE \`${name}\``);
    const [tables] = await conn.query<mysql.RowDataPacket[]>(
      "SELECT table_name AS t FROM information_schema.tables WHERE table_schema = ? AND table_name <> '__drizzle_migrations'",
      [name],
    );
    await conn.query("SET FOREIGN_KEY_CHECKS = 0");
    for (const { t } of tables) await conn.query(`DELETE FROM \`${t}\``);
    await conn.query("SET FOREIGN_KEY_CHECKS = 1");
  } finally {
    await conn.end();
  }
}

export function testSettings(over: Record<string, string> = {}) {
  return loadSettings({
    DATABASE_URL: TEST_DATABASE_URL,
    JWT_SECRET: "test-secret-test-secret-test-secret-123",
    DEFAULT_ADMIN_EMAIL: ADMIN_EMAIL,
    DEFAULT_ADMIN_PASSWORD: ADMIN_PW,
    DEFAULT_USER_EMAIL: USER_EMAIL,
    DEFAULT_USER_PASSWORD: USER_PW,
    STORAGE_DIR: `/tmp/nj-test-${crypto.randomUUID()}`,
    ...over,
  });
}

type Handler = (req: Request, info?: { params?: Promise<Record<string, string>> }) => Promise<Response>;
type Module = Partial<Record<string, Handler>>;

const modules = import.meta.glob<Module>("../app/api/**/route.ts", { eager: true });
const routes = Object.entries(modules).map(([file, mod]) => {
  const segments = file.replace("../app", "").replace("/route.ts", "").split("/").filter(Boolean);
  return { segments, mod };
})
  // Like Next.js: a fixed segment (/api/kits/import) wins over a [param] one (/api/kits/[kitId]).
  .sort((a, b) => a.segments.filter((s) => s.startsWith("[")).length - b.segments.filter((s) => s.startsWith("[")).length);

function match(path: string): { mod: Module; params: Record<string, string> } | null {
  const parts = path.split("?")[0].split("/").filter(Boolean);
  for (const r of routes) {
    if (r.segments.length !== parts.length) continue;
    const params: Record<string, string> = {};
    if (r.segments.every((s, i) => (s.startsWith("[") ? ((params[s.slice(1, -1)] = decodeURIComponent(parts[i])), true) : s === parts[i]))) {
      return { mod: r.mod, params };
    }
  }
  return null;
}

interface Jar {
  [name: string]: { value: string; path: string };
}

export interface Client {
  request(method: string, path: string, opts?: { json?: unknown; body?: FormData; headers?: Record<string, string> }): Promise<Response>;
  get(path: string, headers?: Record<string, string>): Promise<Response>;
  post(path: string, json?: unknown, headers?: Record<string, string>): Promise<Response>;
  patch(path: string, json?: unknown, headers?: Record<string, string>): Promise<Response>;
  put(path: string, json?: unknown, headers?: Record<string, string>): Promise<Response>;
  delete(path: string, headers?: Record<string, string>): Promise<Response>;
  cookies: Jar;
}

export function makeClient(): Client {
  const cookies: Jar = {};
  const request: Client["request"] = async (method, path, opts = {}) => {
    const found = match(path);
    if (!found) return new Response(JSON.stringify({ detail: "Not Found" }), { status: 404 });
    const handler = found.mod[method];
    if (!handler) return new Response(JSON.stringify({ detail: "Method Not Allowed" }), { status: 405 });
    const headers = new Headers(opts.headers);
    const sent = Object.entries(cookies).filter(([, c]) => path.startsWith(c.path));
    if (sent.length) headers.set("cookie", sent.map(([k, c]) => `${k}=${encodeURIComponent(c.value)}`).join("; "));
    let body: string | FormData | undefined = opts.body;
    if (opts.json !== undefined) {
      body = JSON.stringify(opts.json);
      headers.set("content-type", "application/json");
    }
    const req = new Request(`http://localhost${path}`, { method, headers, body });
    const res = await handler(req, { params: Promise.resolve(found.params) });
    for (const line of res.headers.getSetCookie()) {
      const [pair, ...attrs] = line.split(";").map((s) => s.trim());
      const [name, ...v] = pair.split("=");
      const value = decodeURIComponent(v.join("="));
      const p = attrs.find((a) => a.toLowerCase().startsWith("path="))?.slice(5) ?? "/";
      const maxAge = attrs.find((a) => a.toLowerCase().startsWith("max-age="));
      if (maxAge && Number(maxAge.slice(8)) <= 0) delete cookies[name];
      else cookies[name] = { value, path: p };
    }
    return res;
  };
  return {
    request,
    cookies,
    get: (path, headers) => request("GET", path, { headers }),
    post: (path, json, headers) => request("POST", path, { json, headers }),
    patch: (path, json, headers) => request("PATCH", path, { json, headers }),
    put: (path, json, headers) => request("PUT", path, { json, headers }),
    delete: (path, headers) => request("DELETE", path, { headers }),
  };
}

export const bearer = (token: string) => ({ Authorization: `Bearer ${token}` });

export interface TestApp {
  ctx: Ctx;
  client: Client;
  clock: { offsetMs: number };
  login(email: string, password: string, asAdmin?: boolean): Promise<Response>;
  token(email: string, password: string, asAdmin?: boolean): Promise<string>;
  close(): Promise<void>;
}

/** A seeded app on a fresh database, installed as the app the route handlers use. */
export async function testApp(over: Record<string, string> = {}): Promise<TestApp> {
  // Real time, shifted by whatever a test adds to clock.offsetMs.
  const clock = { offsetMs: 0 };
  if (ON_MYSQL) await emptyDatabase();
  const ctx = await createCtx(testSettings(over), () => new Date(Date.now() + clock.offsetMs));
  ctx.llmContext = async () => null; // no model server in tests; a test sets a window to measure requests
  setApp(ctx);
  const client = makeClient();
  const login = (email: string, password: string, asAdmin = false) =>
    client.post("/api/auth/login", { email, password, as_admin: asAdmin });
  return {
    ctx,
    client,
    clock,
    login,
    token: async (email, password, asAdmin = false) => (await (await login(email, password, asAdmin)).json()).access,
    close: async () => {
      setApp(undefined);
      await ctx.close();
    },
  };
}
