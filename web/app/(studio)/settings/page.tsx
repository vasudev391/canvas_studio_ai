import type { Metadata } from "next";
import { Settings } from "@/components/settings/settings";

export const metadata: Metadata = { title: "Settings · NJ Canvas AI Studio" };

export default function Page() {
  return <Settings />;
}
