import type { Metadata } from "next";
import { KitEditor } from "@/components/kits/kit-editor";

export const metadata: Metadata = { title: "Design kit · NJ Canvas AI Studio" };

export default function Page() {
  return <KitEditor />;
}
