import { Icon } from "@/components/ui";
import { sizeLabel } from "@/lib/files";

/** A file waiting to be sent (with Remove) or one already sent. */
export function AttachmentChip({ name, size, image, onRemove }: { name: string; size: number; image: boolean; onRemove?: () => void }) {
  return (
    <span className="inline-flex max-w-full items-center gap-2 rounded-md border border-line bg-bg2 py-1 pl-2 pr-1 text-xs text-text2">
      <Icon name={image ? "image" : "doc"} size={14} className="shrink-0 text-text3" />
      <span className="min-w-0 truncate" title={name}>
        {name}
      </span>
      <span className="shrink-0 font-mono text-[10px] text-text3">{sizeLabel(size)}</span>
      {onRemove ? (
        <button type="button" onClick={onRemove} aria-label={`Remove ${name}`} className="rounded p-0.5 text-text3 hover:bg-bg1 hover:text-text">
          <Icon name="close" size={13} />
        </button>
      ) : (
        <span className="w-1" />
      )}
    </span>
  );
}
