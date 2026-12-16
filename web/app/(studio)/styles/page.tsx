import type { Metadata } from "next";
import { Styles } from "@/components/collab/styles";

export const metadata: Metadata = { title: "Shared styles · NJ Canvas AI Studio" };

export default function Page() {
  return <Styles />;
}
