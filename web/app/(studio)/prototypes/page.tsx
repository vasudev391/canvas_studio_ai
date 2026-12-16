import type { Metadata } from "next";
import { ComingSoon } from "@/components/studio/coming-soon";

export const metadata: Metadata = { title: "Prototypes · NJ Canvas AI Studio" };

export default function Page() {
  return <ComingSoon title="Prototypes" what="Every screen you have generated, across chats, to open, compare or download." />;
}
