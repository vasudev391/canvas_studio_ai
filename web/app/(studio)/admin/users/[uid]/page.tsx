import type { Metadata } from "next";
import { AdminUserDetail } from "@/components/admin/user-detail";

export const metadata: Metadata = { title: "Person · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminUserDetail />;
}
