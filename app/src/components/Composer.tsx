import { useEffect, useRef, useState } from 'react'
import type { Studio } from '../lib/useStudio'

const PLACEHOLDER = {
  brd: 'Paste the BRD text, or attach a file…',
  answers: 'Answer in the form above, or type extra notes here…',
  built: 'Ask for a change, e.g. "Move XIRR to the first card"',
}

export function Composer({ studio }: { studio: Studio }) {
  const { s, ui, actions } = studio
  const box = useRef<HTMLTextAreaElement>(null)
  const fileInput = useRef<HTMLInputElement>(null)
  const [over, setOver] = useState(false)

  // Grow the box with its text, up to 200px.
  useEffect(() => {
    const el = box.current
    if (!el) return
    el.style.height = 'auto'
    el.style.height = Math.min(el.scrollHeight, 200) + 'px'
  }, [ui.draft])

  const submit = (e?: React.FormEvent) => {
    e?.preventDefault()
    if (ui.busy) { actions.stop(); return }
    if (actions.send(ui.draft.trim())) {
      actions.setDraft('')
      if (fileInput.current) fileInput.current.value = ''
    } else box.current?.focus()
  }

  return (
    <div
      className={`composer ${over ? 'over' : ''}`}
      onDragEnter={(e) => { e.preventDefault(); setOver(true) }}
      onDragOver={(e) => { e.preventDefault(); setOver(true) }}
      onDragLeave={(e) => { e.preventDefault(); setOver(false) }}
      onDrop={(e) => { e.preventDefault(); setOver(false); actions.attach(e.dataTransfer.files[0] ?? null) }}
    >
      <form onSubmit={submit} noValidate>
        <label className="sr-only" htmlFor="input">Message</label>
        <textarea
          id="input" ref={box} rows={2} value={ui.draft}
          placeholder={ui.busy ? 'The agent is working… (click ■ to stop)' : PLACEHOLDER[s.stage]}
          onChange={(e) => actions.setDraft(e.target.value)}
          onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); submit() } }}
        />
        <div className="bar">
          <button type="button" className="iconbtn" aria-label="Attach BRD file (PDF, DOCX or TXT)" title="Attach BRD file" onClick={() => fileInput.current?.click()}>
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true"><path d="M21 12.5l-8.5 8.5a5 5 0 01-7-7L14 5.5a3.5 3.5 0 015 5L10.5 19a2 2 0 01-3-3L15 8.5" /></svg>
          </button>
          <input type="file" ref={fileInput} accept=".pdf,.docx,.txt,.md" className="sr-only" tabIndex={-1} onChange={(e) => actions.attach(e.target.files?.[0] ?? null)} />
          {ui.file && (
            <div className="attached">
              <span>📎 {ui.file.name}</span>
              <button type="button" aria-label={`Remove ${ui.file.name}`} onClick={() => { actions.attach(null); if (fileInput.current) fileInput.current.value = '' }}>✕</button>
            </div>
          )}
          <button type="submit" className={`send ${ui.busy ? 'stop' : ''}`} aria-label={ui.busy ? 'Stop the agent' : 'Send'}>
            {ui.busy
              ? <svg width="14" height="14" viewBox="0 0 14 14" aria-hidden="true"><rect width="14" height="14" rx="2" fill="currentColor" /></svg>
              : <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6" /></svg>}
          </button>
        </div>
      </form>
      <p className="hint">Enter to send, Shift+Enter for a new line. Remove client personal data (names, PAN, phone) first.</p>
    </div>
  )
}
