import type { Metadata } from "next";
import { ChangePassword } from "@/components/studio/change-password";

export const metadata: Metadata = { title: "Change password · NJ Canvas AI Studio" };

export default function Page() {
  return <ChangePassword />;
}
