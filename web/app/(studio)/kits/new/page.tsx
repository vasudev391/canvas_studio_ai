import type { Metadata } from "next";
import { Suspense } from "react";
import { KitNew } from "@/components/kits/kit-new";

export const metadata: Metadata = { title: "Make a kit · NJ Canvas AI Studio" };

export default function Page() {
  return (
    <Suspense>
      <KitNew />
    </Suspense>
  );
}
