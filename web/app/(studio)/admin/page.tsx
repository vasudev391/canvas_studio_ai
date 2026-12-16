import type { Metadata } from "next";
import { AdminOverview } from "@/components/admin/overview";

export const metadata: Metadata = { title: "Overview · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminOverview />;
}
