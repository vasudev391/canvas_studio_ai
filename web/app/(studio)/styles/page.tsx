import type { Metadata } from "next";
import { ComingSoon } from "@/components/studio/coming-soon";

export const metadata: Metadata = { title: "Shared styles · NJ Canvas AI Studio" };

export default function Page() {
  return <ComingSoon title="Shared styles" what="Design styles your team shares, and the official ones an admin marks." />;
}
