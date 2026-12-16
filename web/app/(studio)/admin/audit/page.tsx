import type { Metadata } from "next";
import { AdminAudit } from "@/components/admin/lists";

export const metadata: Metadata = { title: "Audit log · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminAudit />;
}
