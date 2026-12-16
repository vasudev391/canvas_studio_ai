import type { Metadata } from "next";
import { Projects } from "@/components/projects/projects";

export const metadata: Metadata = { title: "Projects · NJ Canvas AI Studio" };

export default function Page() {
  return <Projects />;
}
