import { useEffect, useRef, useState, type ReactNode } from 'react'
import { QUICK, SAMPLES } from '../lib/demo'
import type { Studio } from '../lib/useStudio'
import type { ChatMsg, PlanName } from '../lib/types'
import { isInsurance } from '../lib/util'

// The agent's plan for each job. The backend does one call, so the steps move on a timer
// to show progress; the last step only finishes when the answer really arrives.
const PLANS: Record<PlanName, string[]> = {
  analyze: ['Reading the BRD', 'Finding screens, fields and actions', 'Checking what is unclear', 'Writing questions'],
  build: ['Collecting BRD and your answers', 'Applying NJ design rules', 'Writing the HTML screen', 'Running validator checks'],
  change: ['Reading your change', 'Updating the current version', 'Running validator checks'],
  flutter: ['Reading the approved HTML', 'Mapping to Flutter widgets', 'Writing Dart code'],
}

function Agent({ children, className = '' }: { children: ReactNode; className?: string }) {
  return (
    <div className={`msg agent ${className}`}>
      <div className="avatar" aria-hidden="true">AI</div>
      <div className="bubble"><div className="who">NJ Agent</div>{children}</div>
    </div>
  )
}

export function Messages({ studio }: { studio: Studio }) {
  const { s } = studio
  const list = useRef<HTMLDivElement>(null)
  // Keep the newest message in view.
  useEffect(() => { list.current?.scrollTo({ top: list.current.scrollHeight }) }, [s.msgs.length])

  // Only the newest version keeps its quick-change chips.
  const lastVersionId = [...s.msgs].reverse().find((m) => m.kind === 'version')?.id

  return (
    <div className="msgs" ref={list} role="log" aria-live="polite" aria-label="Messages">
      {s.msgs.map((m) => <Message key={m.id} m={m} studio={studio} isLast={m.id === lastVersionId} />)}
    </div>
  )
}

function Message({ m, studio, isLast }: { m: ChatMsg; studio: Studio; isLast: boolean }) {
  const { s, ui, actions } = studio
  switch (m.kind) {
    case 'welcome':
      return (
        <Agent>
          <p>Hi! I turn a BRD or SRS into an NJ-styled screen prototype.</p>
          <p>Paste the requirement text below, or attach a PDF, DOCX or TXT file with the clip button. I'll ask a few questions, then build the screen.</p>
          <div className="suggest">
            <button type="button" className="chip" onClick={() => actions.trySample(SAMPLES.eva.project, SAMPLES.eva.type, SAMPLES.eva.text)}>Try sample: EVA Valuation Report</button>
            <button type="button" className="chip" onClick={() => actions.trySample(SAMPLES.ins.project, SAMPLES.ins.type, SAMPLES.ins.text)}>Try sample: Insurance Policy Report</button>
          </div>
        </Agent>
      )
    case 'restored':
      return <Agent><p>Welcome back. I restored your last session. Click <b>+ New chat</b> to start fresh.</p></Agent>
    case 'user':
      return (
        <div className="msg user">
          <div className="avatar" aria-hidden="true">You</div>
          <div className={`bubble ${m.text.length > 400 ? 'long' : ''}`}>
            {m.fileName && <><div className="file-chip">📎 {m.fileName}</div>{'\n'}</>}
            {m.text}
          </div>
        </div>
      )
    case 'agent':
      return <Agent><p>{m.text}</p></Agent>
    case 'error':
      return (
        <Agent className="error">
          <p><b>Something went wrong.</b></p>
          <p>{m.text}</p>
          {m.retry && <div className="row" style={{ marginTop: 8 }}><button type="button" className="btn small" disabled={ui.busy} onClick={() => actions.retry(m.id, m.retry!)}>Try again</button></div>}
        </Agent>
      )
    case 'working':
      return <Working plan={m.plan} startedAt={m.startedAt} demo={s.settings.demo} />
    case 'worked':
      return (
        <div className="msg agent worked">
          <div className="avatar" aria-hidden="true">AI</div>
          <div className="bubble">
            <details>
              <summary>✓ Worked for {m.seconds.toFixed(1)} s · {PLANS[m.plan].length} steps</summary>
              <ol className="plan">{PLANS[m.plan].map((p) => <li key={p} className="done">{p}</li>)}</ol>
            </details>
          </div>
        </div>
      )
    case 'questions':
      return <Questions m={m} studio={studio} />
    case 'version':
      return <VersionCard index={m.index} studio={studio} isLast={isLast} />
    case 'flutterAsk':
      return <FlutterAsk m={m} studio={studio} />
    case 'flutterReady':
      return (
        <Agent>
          <p>Flutter code is ready: <b>{m.fileName}</b>.</p>
          <div className="row"><button type="button" className="btn secondary small" onClick={() => { actions.setTab('flutter'); actions.setMobileView('output') }}>Open Flutter tab</button></div>
        </Agent>
      )
  }
}

/** "Agent is working" bubble with a live step list and a timer. */
function Working({ plan, startedAt, demo }: { plan: PlanName; startedAt: number; demo: boolean }) {
  const steps = PLANS[plan]
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), 250); return () => clearInterval(t) }, [])
  const every = demo ? 650 : 8000 // move to the next step every ~0.65 s (demo) or ~8 s (real Qwen)
  const step = Math.min(steps.length - 1, Math.floor((now - startedAt) / every))
  return (
    <Agent className="working">
      <div className="typing">
        <span className="dots" aria-hidden="true"><i /><i /><i /></span>
        <span>{steps[step]}…</span>
        <span className="secs">{Math.floor((now - startedAt) / 1000)} s</span>
      </div>
      <ol className="plan">{steps.map((p, n) => <li key={p} className={n < step ? 'done' : n === step ? 'active' : ''}>{p}</li>)}</ol>
    </Agent>
  )
}

/** The agent's questions, shown as a small form inside the chat. */
function Questions({ m, studio }: { m: Extract<ChatMsg, { kind: 'questions' }>; studio: Studio }) {
  const [values, setValues] = useState(m.values)
  const qs = m.analysis.questions
  const setAt = (i: number, v: string) => setValues((old) => old.map((x, n) => (n === i ? v : x)))
  const first = useRef<HTMLInputElement>(null)
  useEffect(() => { if (!m.locked) first.current?.focus() }, [m.locked])

  return (
    <Agent>
      <p>Here's what I understood:</p>
      <div className="summary">{m.analysis.summary || '(No summary returned)'}</div>
      <p>A few questions before I build. Leave any blank and I'll decide.</p>
      <form noValidate onSubmit={(e) => { e.preventDefault(); studio.actions.submitAnswers(m.id, values) }}>
        <fieldset disabled={m.locked}>
          {qs.map((q, i) => (
            <div className="q" key={i}>
              <label htmlFor={`${m.id}-q${i}`}>{i + 1}. {q.question}</label>
              <input type="text" id={`${m.id}-q${i}`} ref={i === 0 ? first : undefined} autoComplete="off" value={values[i] ?? ''} onChange={(e) => setAt(i, e.target.value)} />
              {q.suggestion && <div className="sugs"><button type="button" className="chip" onClick={() => setAt(i, q.suggestion!)}>{q.suggestion}</button></div>}
            </div>
          ))}
          <div className="row" style={{ marginTop: 12 }}>
            <button type="submit" className="btn">Generate screen</button>
            <button type="button" className="btn secondary" onClick={() => setValues(qs.map((q, i) => values[i] || q.suggestion || ''))}>Use all suggestions</button>
          </div>
        </fieldset>
      </form>
    </Agent>
  )
}

/** Agent message with a small card for one version. */
function VersionCard({ index, studio, isLast }: { index: number; studio: Studio; isLast: boolean }) {
  const { s, actions } = studio
  const v = s.versions[index]
  if (!v) return null // older versions may not be saved after a refresh
  const pass = v.checks.filter((c) => c.status === 'pass').length
  const issues = v.checks.filter((c) => c.status !== 'pass')
  const approved = s.approved === index
  const ideas = QUICK[isInsurance(s.brdText + s.settings.project) ? 'ins' : 'eva']
  return (
    <Agent>
      <p>{index === 0 ? "Your screen is ready. It's in the preview." : 'Done. I made a new version with your change.'}</p>
      <div className={`vcard ${approved ? 'is-approved' : ''}`}>
        <div className="vt">
          <span>Version {index + 1} {approved && <span className="approved-tag">✓ Approved</span>}</span>
          <span className={`badge ${issues.some((c) => c.status === 'fail') ? 'bad' : issues.length ? 'warn' : 'ok'}`}>{pass}/{v.checks.length} checks</span>
        </div>
        <div className="vm">{v.seconds != null ? Number(v.seconds).toFixed(1) + ' s · ' : ''}{v.run_id}</div>
        {issues.length > 0 && (
          <div className="issues">
            <p>⚠ {issues.length} check{issues.length > 1 ? 's need' : ' needs'} a look:</p>
            <ul>{issues.map((c) => <li key={c.name}><b>{c.name}</b>{c.detail ? ': ' + c.detail : ''}</li>)}</ul>
            {isLast && (
              <button type="button" className="btn small fix" onClick={() => actions.askChange('Fix the validator issues: ' + issues.map((c) => c.name + (c.detail ? ` (${c.detail})` : '')).join('; '))}>
                Fix {issues.length > 1 ? 'these' : 'this'} for me
              </button>
            )}
          </div>
        )}
        <div className="row">
          <button type="button" className="btn secondary small" onClick={() => actions.showVersion(index)}>View</button>
          <button type="button" className="btn secondary small" onClick={() => actions.approve(index)}>{approved ? 'Unapprove' : 'Approve'}</button>
          <button type="button" className="btn small" onClick={() => actions.askFlutter(index)}>Convert to Flutter</button>
        </div>
      </div>
      {isLast && (
        <div className="quick">
          <p className="quick-label">Try a change, or type your own below:</p>
          <div className="suggest">{ideas.map((t) => <button key={t} type="button" className="chip" onClick={() => actions.askChange(t)}>{t}</button>)}</div>
        </div>
      )}
    </Agent>
  )
}

/** Asks for the Dart file name, then converts. */
function FlutterAsk({ m, studio }: { m: Extract<ChatMsg, { kind: 'flutterAsk' }>; studio: Studio }) {
  const [name, setName] = useState(m.fileName)
  const [err, setErr] = useState('')
  return (
    <Agent>
      <p>I'll convert <b>version {m.index + 1}</b> to Flutter. What should the Dart file be called?</p>
      <form
        noValidate className="row"
        onSubmit={(e) => {
          e.preventDefault()
          const n = name.trim()
          if (!/^[a-z0-9_]+\.dart$/.test(n)) { setErr('Use lower_snake_case ending in .dart, e.g. eva_report.dart'); return }
          setErr('')
          studio.actions.convertFlutter(m.id, m.index, n)
        }}
      >
        <label className="sr-only" htmlFor={`${m.id}-dart`}>Dart file name</label>
        <input type="text" id={`${m.id}-dart`} value={name} disabled={m.locked} spellCheck={false} autoComplete="off" autoFocus={!m.locked} onChange={(e) => setName(e.target.value)} style={{ flex: '1 1 160px', width: 'auto' }} />
        <button type="submit" className="btn small" disabled={m.locked}>Convert</button>
      </form>
      {err && <p className="err" role="alert">{err}</p>}
    </Agent>
  )
}
