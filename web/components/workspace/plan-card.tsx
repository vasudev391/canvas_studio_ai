"use client";

import { useId, useState, type ReactNode } from "react";
import { Button, Icon, MonoLabel, cx } from "@/components/ui";
import type { Plan } from "@/lib/api/types";

/**
 * The model's plan for a request: what it understood, the screens, its approach and
 * questions. Nothing is built until "Approve and build".
 */
export function PlanCard({ plan, busy, onApprove, approveLabel = "Approve and build" }: { plan: Plan; busy: boolean; onApprove?: (answers: string[]) => void; approveLabel?: string }) {
  const waiting = plan.status !== "approved";
  const [picked, setPicked] = useState<string[]>(() => plan.questions.map(() => ""));
  const [typing, setTyping] = useState<boolean[]>(() => plan.questions.map(() => false));
  const [other, setOther] = useState<string[]>(() => plan.questions.map(() => ""));
  const answers = plan.questions.map((_, i) => (typing[i] ? other[i]!.trim() : picked[i]!));
  const answered = answers.filter(Boolean).length;
  const id = useId();

  const at = <T,>(list: T[], i: number, v: T) => list.map((x, j) => (j === i ? v : x));

  return (
    <article aria-labelledby={`${id}-h`} className={cx("rounded-lg border bg-bg2 p-3.5", waiting ? "border-accent/45" : "border-line")}>
      <h3 id={`${id}-h`} className="flex items-center gap-2 font-semibold">
        <Icon name={waiting ? "plan" : "checkCircle"} size={16} className={waiting ? "text-accent" : "text-success"} />
        {waiting ? "Plan · waiting for your approval" : "Plan approved"}
      </h3>
      <Section label="What you want">{plan.summary}</Section>
      {plan.from_images && <Section label="From your screenshot">{plan.from_images}</Section>}
      {plan.screens.length > 0 && (
        <Section label={plan.screens.length === 1 ? "Screen" : `${plan.screens.length} screens`}>
          <ol className="list-inside list-decimal">
            {plan.screens.map((s, i) => (
              <li key={i}>
                <span className="font-medium">{s.name}</span>
                {s.purpose && <span className="text-text2"> · {s.purpose}</span>}
              </li>
            ))}
          </ol>
        </Section>
      )}
      {plan.approach && <Section label="How I'll design it">{plan.approach}</Section>}
      {plan.questions.length > 0 && (
        <Section label={waiting ? "Questions (answer what you can)" : "Your answers"}>
          <ol className="flex flex-col gap-3">
            {plan.questions.map((q, i) =>
              waiting ? (
                <li key={i}>
                  <p id={`${id}-q${i}`}>
                    {i + 1}. {q.question}
                  </p>
                  <div role="group" aria-labelledby={`${id}-q${i}`} className="mt-1.5 flex flex-wrap gap-1.5">
                    {q.options.map((o) => {
                      const on = !typing[i] && picked[i] === o;
                      return (
                        <Choice key={o} on={on} onClick={() => (setTyping(at(typing, i, false)), setPicked(at(picked, i, on ? "" : o)))}>
                          {o}
                        </Choice>
                      );
                    })}
                    <Choice on={typing[i]!} onClick={() => setTyping(at(typing, i, !typing[i]))}>
                      {q.options.length ? "Other…" : "Answer"}
                    </Choice>
                  </div>
                  {typing[i] && (
                    <input
                      autoFocus
                      aria-label={`Your answer to question ${i + 1}`}
                      value={other[i]}
                      onChange={(e) => setOther(at(other, i, e.target.value))}
                      className="mt-2 h-9 w-full rounded-md border border-line bg-bg1 px-2.5 text-[13px] outline-none focus:border-accent"
                    />
                  )}
                </li>
              ) : (
                <li key={i}>
                  <p className="text-text2">
                    {i + 1}. {q.question}
                  </p>
                  <p>{plan.answers[i] || <span className="text-text3">No answer</span>}</p>
                </li>
              ),
            )}
          </ol>
        </Section>
      )}
      {waiting && onApprove && (
        <div className="mt-3.5 flex flex-wrap items-center justify-end gap-2.5">
          <p className="min-w-0 flex-1 text-[11px] leading-snug text-text3">
            {plan.questions.length ? `${answered} of ${plan.questions.length} answered. ` : ""}Not right? Reply below and I&apos;ll plan again.
          </p>
          <Button kind="primary" dense icon="play" busy={busy} onClick={() => onApprove(answers)}>
            {approveLabel}
          </Button>
        </div>
      )}
    </article>
  );
}

const Section = ({ label, children }: { label: string; children: ReactNode }) => (
  <div className="mt-3">
    <MonoLabel>{label}</MonoLabel>
    <div className="mt-1 text-[13px] leading-normal [overflow-wrap:anywhere]">{children}</div>
  </div>
);

const Choice = ({ on, onClick, children }: { on: boolean; onClick: () => void; children: ReactNode }) => (
  <button
    type="button"
    aria-pressed={on}
    onClick={onClick}
    className={cx("min-h-7 rounded-full border px-2.5 py-1 text-xs", on ? "border-accent bg-accent/15 text-text" : "border-line text-text2 hover:border-line-strong hover:text-text")}
  >
    {children}
  </button>
);
