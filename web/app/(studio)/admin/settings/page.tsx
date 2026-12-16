import type { Metadata } from "next";
import { AdminSettings } from "@/components/admin/config";

export const metadata: Metadata = { title: "Settings · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminSettings />;
}
