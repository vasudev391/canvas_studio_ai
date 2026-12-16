import { Suspense } from "react";
import { StudioShell } from "@/components/studio/shell";
import { StudioDataProvider } from "@/components/studio/studio-data";
import { Spinner } from "@/components/ui";

/** Every signed-in page: the shared data and the studio frame. */
export default function StudioLayout({ children }: LayoutProps<"/">) {
  return (
    <Suspense
      fallback={
        <div className="flex h-dvh items-center justify-center bg-bg1 text-accent" role="status" aria-label="Loading the studio">
          <Spinner size={22} />
        </div>
      }
    >
      <StudioDataProvider>
        <StudioShell>{children}</StudioShell>
      </StudioDataProvider>
    </Suspense>
  );
}
