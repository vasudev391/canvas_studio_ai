import type { Metadata } from "next";
import { Suspense } from "react";
import { AuthFrame } from "./auth-frame";
import { LoginForm } from "./login-form";

export const metadata: Metadata = { title: "Sign in · NJ Canvas AI Studio" };

/** Sign-in. */
export default function LoginPage() {
  return (
    <AuthFrame>
      <Suspense>
        <LoginForm />
      </Suspense>
    </AuthFrame>
  );
}
