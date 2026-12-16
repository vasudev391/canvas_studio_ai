import type { Metadata } from "next";
import { ProjectDetail } from "@/components/projects/project-detail";

export const metadata: Metadata = { title: "Project · NJ Canvas AI Studio" };

export default function Page() {
  return <ProjectDetail />;
}
