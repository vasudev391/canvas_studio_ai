import { describe, expect, it, vi } from "vitest";
import { api, ApiError } from "@/lib/api/client";

function fakeFetch(status: number, body: unknown) {
  return vi.fn(async () => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } }));
}

describe("api", () => {
  it("calls /api with the path and parses JSON", async () => {
    const f = fakeFetch(200, { ok: true });
    await expect(api("/health", {}, f)).resolves.toEqual({ ok: true });
    expect(f).toHaveBeenCalledWith("/api/health", expect.anything());
  });

  it("adds the CSRF header and JSON type only on state-changing calls", async () => {
    const f = fakeFetch(200, {});
    await api("/chats", { method: "POST", body: JSON.stringify({ title: "x" }) }, f);
    await api("/chats", {}, f);
    const [post, get] = f.mock.calls.map((c) => (c as unknown as [string, RequestInit])[1].headers as Headers);
    expect(post.get("X-NJ-CSRF")).toBe("1");
    expect(post.get("Content-Type")).toBe("application/json");
    expect(get.get("X-NJ-CSRF")).toBeNull();
  });

  it("throws ApiError with FastAPI's detail", async () => {
    const f = fakeFetch(404, { detail: "That screen wasn't found." });
    await expect(api("/revisions/x/html", {}, f)).rejects.toEqual(new ApiError(404, "That screen wasn't found."));
  });

  it("refreshes the session once on a 401 and repeats the call", async () => {
    const answers = [
      new Response(JSON.stringify({ detail: "expired" }), { status: 401 }),
      new Response("{}", { status: 200 }),
      new Response(JSON.stringify({ id: "u1" }), { status: 200 }),
    ];
    const f = vi.fn(async () => answers.shift()!);
    await expect(api("/me", {}, f)).resolves.toEqual({ id: "u1" });
    expect(f.mock.calls.map((c) => (c as unknown as [string])[0])).toEqual(["/api/me", "/api/auth/refresh", "/api/me"]);
  });

  it("gives up with the 401 when the refresh fails", async () => {
    const f = vi.fn(async (url: string) => new Response(JSON.stringify({ detail: url.endsWith("refresh") ? "no" : "Sign in again." }), { status: 401 }));
    await expect(api("/me", {}, f as unknown as typeof fetch)).rejects.toEqual(new ApiError(401, "Sign in again."));
    expect(f).toHaveBeenCalledTimes(2);
  });
});
