"use client";

import { useEffect, useId, useRef, type ReactNode } from "react";
import { Button } from "./index";

/** A modal built on the native <dialog>: focus stays inside, Esc closes, focus returns after. */
export function Dialog({ open, onClose, title, children, wide }: { open: boolean; onClose: () => void; title: string; children: ReactNode; wide?: boolean }) {
  const ref = useRef<HTMLDialogElement>(null);
  const id = useId();
  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    if (open && !d.open) d.showModal();
    if (!open && d.open) d.close();
  }, [open]);
  return (
    <dialog
      ref={ref}
      aria-labelledby={id}
      onClose={onClose}
      onClick={(e) => e.target === e.currentTarget && onClose()}
      className={`m-auto w-[calc(100vw-32px)] rounded-xl border border-line bg-bg1 p-0 text-text shadow-2xl backdrop:bg-black/55 ${wide ? "max-w-2xl" : "max-w-md"}`}
    >
      {open && (
        <div className="p-5">
          <h2 id={id} className="text-lg font-semibold">
            {title}
          </h2>
          <div className="mt-3">{children}</div>
        </div>
      )}
    </dialog>
  );
}

/** Asks before something that can't be undone. */
export function Confirm({
  open,
  onClose,
  title,
  body,
  action,
  busy,
  onConfirm,
}: {
  open: boolean;
  onClose: () => void;
  title: string;
  body: ReactNode;
  action: string;
  busy?: boolean;
  onConfirm: () => void;
}) {
  return (
    <Dialog open={open} onClose={onClose} title={title}>
      <div className="text-sm leading-relaxed text-text2">{body}</div>
      <div className="mt-5 flex justify-end gap-2">
        <Button kind="ghost" onClick={onClose} autoFocus>
          Cancel
        </Button>
        <Button kind="primary" busy={busy} onClick={onConfirm}>
          {action}
        </Button>
      </div>
    </Dialog>
  );
}
