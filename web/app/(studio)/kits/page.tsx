import type { Metadata } from "next";
import { Kits } from "@/components/kits/kits";

export const metadata: Metadata = { title: "Design kits · NJ Canvas AI Studio" };

export default function Page() {
  return <Kits />;
}
