import type { Metadata } from "next";
import { ComingSoon } from "@/components/studio/coming-soon";

export const metadata: Metadata = { title: "Shared with me · NJ Canvas AI Studio" };

export default function Page() {
  return <ComingSoon title="Shared with me" what="Chats colleagues shared with you, to view and comment on." />;
}
