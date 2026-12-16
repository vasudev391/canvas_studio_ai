import { ButtonLink, MonoLabel } from "@/components/ui";

/** A studio area whose screen hasn't moved over from the Flutter app yet. */
export function ComingSoon({ title, what }: { title: string; what: string }) {
  return (
    <div className="mx-auto w-full max-w-2xl px-6 py-12">
      <MonoLabel>Moving over from the Flutter app</MonoLabel>
      <h1 className="mt-2 text-[28px] font-semibold">{title}</h1>
      <p className="mt-3 leading-relaxed text-text2">{what}</p>
      <p className="mt-2 leading-relaxed text-text2">This screen arrives in the next step of the move. Its API already works here.</p>
      <div className="mt-6">
        <ButtonLink href="/" kind="primary" icon="plus">
          New chat
        </ButtonLink>
      </div>
    </div>
  );
}
