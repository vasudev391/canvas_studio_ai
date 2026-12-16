import type { Metadata } from "next";
import { SharedList } from "@/components/collab/shared";

export const metadata: Metadata = { title: "Shared with me · NJ Canvas AI Studio" };

export default function Page() {
  return <SharedList />;
}
