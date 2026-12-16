import type { Metadata } from "next";
import { AdminPrompts } from "@/components/admin/lists";

export const metadata: Metadata = { title: "Prompts · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminPrompts />;
}
