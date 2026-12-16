import type { Metadata } from "next";
import { Workspace } from "@/components/workspace/workspace";

export const metadata: Metadata = { title: "Chat · NJ Canvas AI Studio" };

export default function ChatPage() {
  return <Workspace />;
}
