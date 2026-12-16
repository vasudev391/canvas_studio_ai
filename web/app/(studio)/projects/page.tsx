import type { Metadata } from "next";
import { ComingSoon } from "@/components/studio/coming-soon";

export const metadata: Metadata = { title: "Reference projects · NJ Canvas AI Studio" };

export default function Page() {
  return <ComingSoon title="Reference projects" what="Import your Flutter project so new screens use its colours, widgets and conventions." />;
}
