import type { Metadata } from "next";
import { ComingSoon } from "@/components/studio/coming-soon";

export const metadata: Metadata = { title: "Admin panel · NJ Canvas AI Studio" };

export default function Page() {
  return <ComingSoon title="Admin panel" what="Approve people, set limits, see usage, prompts and the audit log." />;
}
