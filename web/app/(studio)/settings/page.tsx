import type { Metadata } from "next";
import { ComingSoon } from "@/components/studio/coming-soon";

export const metadata: Metadata = { title: "Settings · NJ Canvas AI Studio" };

export default function Page() {
  return <ComingSoon title="Settings" what="Your account, theme, and for admins the AI model servers." />;
}
