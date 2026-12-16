import type { Metadata } from "next";
import { SharedChatView } from "@/components/collab/shared";

export const metadata: Metadata = { title: "Shared chat · NJ Canvas AI Studio" };

export default function Page() {
  return <SharedChatView />;
}
