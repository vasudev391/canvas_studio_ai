import type { Metadata } from "next";
import { AdminProjects } from "@/components/admin/lists";

export const metadata: Metadata = { title: "Projects · Admin · NJ Canvas AI Studio" };

export default function Page() {
  return <AdminProjects />;
}
