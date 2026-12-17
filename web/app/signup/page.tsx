import type { Metadata } from "next";
import { AuthFrame } from "../login/auth-frame";
import { SignupForm } from "./signup-form";

export const metadata: Metadata = { title: "Create an account · NJ Canvas AI Studio" };

/** Self sign-up, when an admin has opened it. New accounts wait for approval. */
export default function SignupPage() {
  return (
    <AuthFrame>
      <SignupForm />
    </AuthFrame>
  );
}
