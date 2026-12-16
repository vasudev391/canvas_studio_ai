import type { Metadata } from "next";
import { AdminLimits } from "@/components/admin/config";

export const metadata: Metadata = { title: "Plans and limits · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminLimits />;
}
