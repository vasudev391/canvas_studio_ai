/**
 * Sends queued emails (approval, rejection, new sign-up) through the SMTP relay.
 * Without SMTP settings they stay queued; admins still see pending users in the panel.
 */
import { eq } from "drizzle-orm";
import nodemailer from "nodemailer";
import type { Settings } from "../config";
import type { Ctx } from "../context";
import { emailOutbox } from "../db/schema";

export type Sender = (to: string, subject: string, body: string) => Promise<void>;

export function render(template: string, payload: Record<string, unknown>, s: Pick<Settings, "APP_URL">): [string, string] {
  const name = (payload.name as string) || "there";
  switch (template) {
    case "approved":
      return ["Your NJ Canvas AI access is approved", `Hi ${name},\n\nYour access is approved. Sign in here: ${s.APP_URL}\n\nNJ Canvas AI`];
    case "rejected":
      return [
        "Your NJ Canvas AI access request",
        `Hi ${name},\n\nYour request for access was not approved. Contact the NJ Canvas AI admins if you think this is a mistake.\n\nNJ Canvas AI`,
      ];
    case "signup_pending":
      return [
        "New NJ Canvas AI access request",
        `${payload.name} (${payload.email}) asked for access.\nReason: ${payload.reason || "—"}\n\nReview it in the admin panel: ${s.APP_URL}`,
      ];
    default:
      return ["NJ Canvas AI", JSON.stringify(payload)];
  }
}

/** STARTTLS on 587 (TLS from the start on 465), signing in when a user is set. */
export function smtpSender(s: Settings): Sender {
  const transport = nodemailer.createTransport({
    host: s.SMTP_HOST,
    port: s.SMTP_PORT,
    secure: s.SMTP_PORT === 465,
    requireTLS: s.SMTP_PORT !== 465,
    auth: s.SMTP_USER ? { user: s.SMTP_USER, pass: s.SMTP_PASSWORD } : undefined,
    connectionTimeout: 20_000,
  });
  return async (to, subject, text) => {
    await transport.sendMail({ from: s.SMTP_FROM || s.SMTP_USER, to, subject, text });
  };
}

/** Sends queued mail; returns how many were sent. A message that fails [maxAttempts] times is marked failed. */
export async function sendPending(ctx: Ctx, sender?: Sender, maxAttempts = 5): Promise<number> {
  if (!ctx.settings.SMTP_HOST) return 0;
  const send = sender ?? smtpSender(ctx.settings);
  let sent = 0;
  for (const m of await ctx.db.select().from(emailOutbox).where(eq(emailOutbox.status, "queued"))) {
    const [subject, body] = render(m.template, m.payload_json ?? {}, ctx.settings);
    const attempts = m.attempts + 1;
    try {
      await send(m.to_email, subject, body);
      await ctx.db.update(emailOutbox).set({ attempts, status: "sent", sent_at: ctx.now() }).where(eq(emailOutbox.id, m.id));
      sent++;
    } catch {
      // Retried on the next run, then given up.
      await ctx.db.update(emailOutbox).set({ attempts, status: attempts >= maxAttempts ? "failed" : "queued" }).where(eq(emailOutbox.id, m.id));
    }
  }
  return sent;
}
