import type { Metadata } from "next";
import { History } from "@/components/studio/history";

export const metadata: Metadata = { title: "Chat history · NJ Canvas AI Studio" };

export default function Page() {
  return <History />;
}
