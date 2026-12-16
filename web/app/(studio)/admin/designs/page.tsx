import type { Metadata } from "next";
import { AdminDesigns } from "@/components/admin/lists";

export const metadata: Metadata = { title: "Designs · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminDesigns />;
}
