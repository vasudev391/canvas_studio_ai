import { useCallback, useEffect, useLayoutEffect, useRef, type KeyboardEvent } from 'react'
import type { Studio } from '../lib/useStudio'
import type { Check, DeviceKind, TabId } from '../lib/types'
import { download } from '../lib/util'

const TABS: { id: TabId; label: string }[] = [
  { id: 'preview', label: 'Preview' },
  { id: 'code', label: 'Code' },
  { id: 'checks', label: 'Checks' },
  { id: 'flutter', label: 'Flutter' },
  { id: 'history', label: 'History' },
]

export function Output({ studio }: { studio: Studio }) {
  const { s, ui, actions } = studio
  const v = s.current >= 0 ? s.versions[s.current] : null
  const tabRefs = useRef<Record<string, HTMLButtonElement | null>>({})

  const select = (id: TabId) => {
    actions.setTab(id)
    if (id === 'history') actions.refreshLogs()
  }
  // Arrow keys move between tabs.
  const onKey = (e: KeyboardEvent, i: number) => {
    const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0
    if (!d) return
    const next = TABS[(i + d + TABS.length) % TABS.length].id
    select(next)
    tabRefs.current[next]?.focus()
  }

  const fails = v ? v.checks.filter((c) => c.status === 'fail').length : 0

  return (
    <section className="out" aria-label="Output">
      <div className="out-head">
        <div className="tabs" role="tablist" aria-label="Output views">
          {TABS.map((t, i) => (
            <button
              key={t.id} ref={(el) => { tabRefs.current[t.id] = el }}
              className="tab" role="tab" id={`tab-${t.id}`} aria-controls={`p-${t.id}`}
              aria-selected={ui.tab === t.id} tabIndex={ui.tab === t.id ? 0 : -1}
              onClick={() => select(t.id)} onKeyDown={(e) => onKey(e, i)}
            >
              {t.label}
              {t.id === 'checks' && <span className={`badge ${v && v.checks.length ? (fails ? 'bad' : 'ok') : ''}`}>{v && v.checks.length ? (fails ? `${fails} fail` : 'ok') : '–'}</span>}
            </button>
          ))}
        </div>
        {s.versions.length > 0 && (
          <div className="vsel">
            <label htmlFor="versionSel">Version</label>
            <select id="versionSel" value={s.current} onChange={(e) => actions.showVersion(Number(e.target.value))}>
              {s.versions.map((x, n) => <option key={n} value={n}>v{n + 1}{s.approved === n ? ' ✓' : ''}: {x.note.slice(0, 40)}</option>)}
            </select>
          </div>
        )}
      </div>

      {ui.tab === 'preview' && (
        <div className="tabpanel" role="tabpanel" id="p-preview" aria-labelledby="tab-preview">
          <div className="preview-bar">
            <div className="devices" role="group" aria-label="Preview size">
              {(['phone', 'tablet', 'desktop'] as DeviceKind[]).map((d) => (
                <button key={d} type="button" aria-pressed={ui.device === d} onClick={() => actions.setDevice(d)}>{d[0].toUpperCase() + d.slice(1)}</button>
              ))}
            </div>
            {v && (
              <div className="meta">
                <span>Version: <b>{s.current + 1} of {s.versions.length}</b></span>
                <span>Run: <b>{v.run_id || '–'}</b></span>
                <span>Time: <b>{v.seconds != null ? Number(v.seconds).toFixed(1) + ' s' : '–'}</b></span>
                <span>Checks: <b>{v.checks.filter((c) => c.status === 'pass').length}/{v.checks.length}</b></span>
                {s.approved === s.current && <span className="appr">✓ Approved</span>}
              </div>
            )}
          </div>
          <Device kind={ui.device} html={v?.html ?? null} />
        </div>
      )}

      {ui.tab === 'code' && (
        <div className="tabpanel" role="tabpanel" id="p-code" aria-labelledby="tab-code">
          {v ? (
            <>
              <div className="code-actions">
                <button type="button" className="btn secondary small" onClick={() => copy(v.html, actions.toast)}>Copy HTML</button>
                <button type="button" className="btn secondary small" onClick={() => download(`${(s.settings.project.trim() || 'screen').replace(/\s+/g, '_')}_v${s.current + 1}.html`, v.html, 'text/html')}>Download .html</button>
              </div>
              <pre className="code" tabIndex={0} aria-label="Generated HTML code">{v.html}</pre>
            </>
          ) : <Empty title="No HTML yet" text="The generated HTML will show here." />}
        </div>
      )}

      {ui.tab === 'checks' && (
        <div className="tabpanel" role="tabpanel" id="p-checks" aria-labelledby="tab-checks">
          {v && v.checks.length ? <Checks checks={v.checks} /> : <Empty title="No checks yet" text="The validator runs on every generated screen." />}
        </div>
      )}

      {ui.tab === 'flutter' && (
        <div className="tabpanel" role="tabpanel" id="p-flutter" aria-labelledby="tab-flutter">
          {s.dart ? (
            <>
              <div className="code-actions">
                <button type="button" className="btn secondary small" onClick={() => copy(s.dart!.code, actions.toast)}>Copy Dart</button>
                <button type="button" className="btn secondary small" onClick={() => download(s.dart!.name, s.dart!.code, 'text/plain')}>Download .dart</button>
              </div>
              <pre className="code" tabIndex={0} aria-label="Generated Dart code">{s.dart.code}</pre>
            </>
          ) : <Empty title="No Dart code yet" text='Click "Convert to Flutter" on a version in the chat.' />}
        </div>
      )}

      {ui.tab === 'history' && (
        <div className="tabpanel" role="tabpanel" id="p-history" aria-labelledby="tab-history">
          <div className="code-actions">
            <button type="button" className="btn secondary small" onClick={actions.refreshLogs}>Refresh</button>
            <button type="button" className="btn secondary small" onClick={() => download('run_history.json', JSON.stringify(ui.runs, null, 2), 'application/json')}>Export run_history.json</button>
          </div>
          <div role="status" className="hint logs-status">{ui.logsStatus}</div>
          {ui.runs.length > 0 && (
            <div className="table-wrap">
              <table>
                <thead><tr><th scope="col">Run id</th><th scope="col">Time</th><th scope="col">Step</th><th scope="col">Project</th><th scope="col">Seconds</th><th scope="col">Result</th></tr></thead>
                <tbody>
                  {ui.runs.map((r, i) => (
                    <tr key={r.run_id + i} title={r.error}>
                      <td className="id">{r.run_id}</td>
                      <td>{r.time ? new Date(r.time).toLocaleString() : '–'}</td>
                      <td>{r.step}</td>
                      <td>{r.project}</td>
                      <td>{r.seconds != null ? Number(r.seconds).toFixed(1) : '–'}</td>
                      <td className={r.ok === false ? 'status-err' : 'status-ok'}>{r.ok === false ? 'Error' : 'OK'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}
    </section>
  )
}

async function copy(text: string, toast: (m: string) => void) {
  try { await navigator.clipboard.writeText(text); toast('Copied') }
  catch { toast('Copy failed. Select the code and press Ctrl+C.') }
}

function Empty({ title, text }: { title: string; text: string }) {
  return <div className="empty"><strong>{title}</strong>{text}</div>
}

function Checks({ checks }: { checks: Check[] }) {
  return (
    <ul className="checks">
      {checks.map((c, i) => {
        const st = String(c.status).toLowerCase()
        const s = st === 'pass' || st === 'fail' || st === 'warn' ? st : 'warn'
        return (
          <li key={i}>
            <span className={`mark ${s}`}>{s.toUpperCase()}</span>
            <div><div className="name">{c.name}</div><div className="detail">{c.detail}</div></div>
          </li>
        )
      })}
    </ul>
  )
}

/** The device is drawn at its real size and scaled down to fit the pane. */
function Device({ kind, html }: { kind: DeviceKind; html: string | null }) {
  const stage = useRef<HTMLDivElement>(null)
  const dev = useRef<HTMLDivElement>(null)
  const fit = useCallback(() => {
    const st = stage.current, d = dev.current
    if (!st || !d) return
    const w = d.offsetWidth, h = d.offsetHeight, avail = st.clientWidth
    const scale = Math.min(1, avail / w)
    d.style.transform = `translateX(${Math.max(0, (avail - w * scale) / 2)}px) scale(${scale})`
    st.style.height = Math.ceil(h * scale) + 'px'
  }, [])
  useLayoutEffect(fit, [kind, fit])
  useEffect(() => {
    const ro = new ResizeObserver(fit)
    if (stage.current) ro.observe(stage.current)
    return () => ro.disconnect()
  }, [fit])

  return (
    <div className="stage" ref={stage}>
      <div className={`device ${kind}`} ref={dev}>
        {html
          // Sandboxed iframe: the generated HTML cannot touch this page.
          ? <iframe title="Generated screen preview" sandbox="allow-scripts" srcDoc={html} />
          : <div className="phone-empty">Your screen will appear here.<br />Send a BRD in the chat to start.</div>}
      </div>
    </div>
  )
}
