import type { Metadata } from "next";
import { AdminUsers } from "@/components/admin/users";

export const metadata: Metadata = { title: "Users · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminUsers />;
}
