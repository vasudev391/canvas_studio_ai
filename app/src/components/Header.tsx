import { useEffect, useState } from 'react'
import type { Studio } from '../lib/useStudio'

const PILL = { demo: ['Demo data', ''], checking: ['Checking…', ''], ok: ['Backend connected', 'ok'], offline: ['Backend offline', 'bad'] } as const

export function Header({ studio }: { studio: Studio }) {
  const { s, ui, actions } = studio
  const [label, cls] = PILL[ui.conn]
  const hasWork = s.msgs.some((m) => m.kind !== 'welcome' && m.kind !== 'restored')

  // If there is work on screen, the first click asks, the second click (within 4 s) clears.
  const [armed, setArmed] = useState(false)
  useEffect(() => {
    if (!armed) return
    const t = setTimeout(() => setArmed(false), 4000)
    return () => clearTimeout(t)
  }, [armed])
  const onNew = () => {
    if (hasWork && !armed) { setArmed(true); return }
    setArmed(false)
    actions.newChat()
  }

  return (
    <header className="top">
      <div className="brand">
        <div className="logo" aria-hidden="true">NJ</div>
        <h1>NJ Canvas AI Studio</h1>
      </div>
      <div className="top-tools">
        <button type="button" className="hbtn" onClick={onNew}>{armed ? 'Click again to clear chat' : '+ New chat'}</button>
        <label className="switch">
          <input type="checkbox" checked={s.settings.demo} onChange={(e) => actions.updateSettings({ demo: e.target.checked })} /> Demo mode
        </label>
        {!s.settings.demo && (
          <div className="api-url">
            <label htmlFor="apiBase">API</label>
            <input
              type="text" id="apiBase" defaultValue={s.settings.apiBase} spellCheck={false} autoComplete="off"
              onBlur={(e) => actions.updateSettings({ apiBase: e.target.value.trim() })}
              onKeyDown={(e) => { if (e.key === 'Enter') e.currentTarget.blur() }}
            />
          </div>
        )}
        <span className={`pill ${cls}`} role="status">{label}</span>
      </div>
    </header>
  )
}
