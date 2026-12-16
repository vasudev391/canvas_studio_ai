import type { Metadata } from "next";
import { Home } from "@/components/home/home";

export const metadata: Metadata = { title: "New chat · NJ Canvas AI Studio" };

export default function HomePage() {
  return <Home />;
}
