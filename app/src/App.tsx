import { Composer } from './components/Composer'
import { Header } from './components/Header'
import { Messages } from './components/Messages'
import { Output } from './components/Output'
import { useStudio } from './lib/useStudio'

/*
  NJ Canvas AI Studio
  Layout: LEFT = chat with the agent, RIGHT = output (preview, code, checks, Flutter, history).
  On a phone the two panes become two views, switched with the bar at the bottom.

  How the chat works (3 stages):
    1. "brd"     : the first message (text and/or file) is the BRD    -> POST /api/analyze-brd
    2. "answers" : the agent's questions show as a form in the chat   -> POST /api/generate-ui
    3. "built"   : every new message is a change request (new version) -> POST /api/generate-ui (refinement)
  "Convert to Flutter" on a version card                               -> POST /api/to-flutter
  History tab                                                           -> GET  /api/logs
*/
export default function App() {
  const studio = useStudio()
  const { s, ui, actions } = studio
  return (
    <>
      <Header studio={studio} />
      <main data-view={ui.mobileView}>
        <section className="chat" aria-label="Chat with the agent">
          <div className="chat-head">
            <div>
              <label htmlFor="project">Project</label>
              <input type="text" id="project" autoComplete="off" value={s.settings.project} onChange={(e) => actions.updateSettings({ project: e.target.value })} />
            </div>
            <div>
              <label htmlFor="screenType">Screen type</label>
              <select id="screenType" value={s.settings.screenType} onChange={(e) => actions.updateSettings({ screenType: e.target.value })}>
                <option>Report screen</option><option>Form / data entry</option><option>Dashboard</option><option>List + detail</option>
              </select>
            </div>
            <div>
              <label htmlFor="typography">Typography</label>
              <select id="typography" value={s.settings.typography} onChange={(e) => actions.updateSettings({ typography: e.target.value as 'standard' | 'compact' })}>
                <option value="standard">Standard</option><option value="compact">Compact</option>
              </select>
            </div>
          </div>
          <Messages studio={studio} />
          <Composer studio={studio} />
        </section>
        <Output studio={studio} />
      </main>

      {/* Phone only: switch between the chat and the output. */}
      <nav className="mobile-nav" aria-label="Views">
        <button type="button" aria-pressed={ui.mobileView === 'chat'} onClick={() => actions.setMobileView('chat')}>Chat</button>
        <button type="button" aria-pressed={ui.mobileView === 'output'} onClick={() => actions.setMobileView('output')}>
          Screen{s.versions.length > 0 && <span className="badge">v{s.current + 1}</span>}
        </button>
      </nav>

      <div className={`toast ${ui.toastMsg ? 'show' : ''}`} role="status" aria-live="polite">{ui.toastMsg}</div>
    </>
  )
}
