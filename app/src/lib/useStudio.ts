// All the app's state and actions in one place.
// Components only read `s` (saved session) and `ui` (screen-only state) and call the actions.
import { useCallback, useEffect, useRef, useState } from 'react'
import { api } from './api'
import type { Answer, ChatMsg, DeviceKind, PlanName, Retry, Run, Settings, Stage, TabId, Version } from './types'
import { STOPPED, stripFences, uid } from './util'

export interface Session {
  settings: Settings
  stage: Stage
  brdText: string
  fileName?: string
  answers: Answer[]
  extraNotes: string
  versions: Version[]
  current: number // version shown on the right (-1 = none)
  approved: number // approved version (-1 = none)
  dart: { name: string; code: string } | null
  msgs: ChatMsg[]
}

const STORE = 'nj-canvas-session-v2'
const MAX_VERSIONS_SAVED = 20

const defaultSettings: Settings = { demo: true, apiBase: 'http://localhost:8000', project: 'EVA', screenType: 'Report screen', typography: 'standard' }

function freshSession(settings: Settings): Session {
  return { settings, stage: 'brd', brdText: '', answers: [], extraNotes: '', versions: [], current: -1, approved: -1, dart: null, msgs: [{ id: uid(), kind: 'welcome' }] }
}

// Load the last session from this browser, if there is one.
function load(): Session {
  try {
    const saved = JSON.parse(localStorage.getItem(STORE) || 'null') as Session | null
    if (saved && Array.isArray(saved.msgs)) {
      const msgs = saved.msgs.filter((m) => m.kind !== 'working' && m.kind !== 'restored')
      const hasWork = msgs.some((m) => m.kind !== 'welcome')
      return {
        ...freshSession({ ...defaultSettings, ...saved.settings }),
        ...saved,
        settings: { ...defaultSettings, ...saved.settings },
        msgs: hasWork ? [{ id: uid(), kind: 'restored' }, ...msgs] : msgs,
      }
    }
  } catch { /* broken or blocked storage: start fresh */ }
  return freshSession(defaultSettings)
}

export type Conn = 'demo' | 'checking' | 'ok' | 'offline'

export function useStudio() {
  const [s, setS] = useState<Session>(load)
  const ref = useRef(s)
  // Update state and keep `ref` in step, so async code always sees the latest session.
  const set = useCallback((fn: (prev: Session) => Session) => {
    setS((prev) => { const next = fn(prev); ref.current = next; return next })
  }, [])

  // Screen-only state (not saved).
  const [busy, setBusy] = useState(false)
  const [file, setFile] = useState<File | null>(null)
  const [draft, setDraft] = useState('') // text in the message box
  const [tab, setTab] = useState<TabId>('preview')
  const [device, setDevice] = useState<DeviceKind>('phone')
  const [mobileView, setMobileView] = useState<'chat' | 'output'>('chat')
  const [toastMsg, setToastMsg] = useState('')
  const [runs, setRuns] = useState<Run[]>([])
  const [logsStatus, setLogsStatus] = useState('')
  const [conn, setConn] = useState<Conn>(s.settings.demo ? 'demo' : 'checking')
  const ctrl = useRef<AbortController | null>(null)
  const toastTimer = useRef<number | undefined>(undefined)

  const toast = useCallback((msg: string) => {
    setToastMsg(msg)
    clearTimeout(toastTimer.current)
    toastTimer.current = window.setTimeout(() => setToastMsg(''), 2600)
  }, [])

  // Save after every change (only the newest versions, to stay under the storage limit).
  useEffect(() => {
    try {
      localStorage.setItem(STORE, JSON.stringify({ ...s, versions: s.versions.slice(-MAX_VERSIONS_SAVED) }))
    } catch { /* storage full: the app still works, it just won't remember */ }
  }, [s])

  /* ---------- small helpers ---------- */
  const push = useCallback((...m: ChatMsg[]) => set((p) => ({ ...p, msgs: [...p.msgs, ...m] })), [set])
  const patchMsg = useCallback((id: string, patch: Partial<ChatMsg>) =>
    set((p) => ({ ...p, msgs: p.msgs.map((m) => (m.id === id ? ({ ...m, ...patch } as ChatMsg) : m)) })), [set])

  /** Show the "agent is working" bubble. Returns finish(ok). */
  const startWork = useCallback((plan: PlanName) => {
    const id = uid()
    const startedAt = Date.now()
    push({ id, kind: 'working', plan, startedAt })
    const c = new AbortController()
    ctrl.current = c
    setBusy(true)
    const finish = (ok: boolean) => {
      setBusy(false)
      ctrl.current = null
      set((p) => ({
        ...p,
        msgs: ok
          ? p.msgs.map((m) => (m.id === id ? { id, kind: 'worked', plan, seconds: (Date.now() - startedAt) / 1000 } : m))
          : p.msgs.filter((m) => m.id !== id),
      }))
    }
    return { signal: c.signal, finish }
  }, [push, set])

  const fail = useCallback((err: unknown, retry?: Retry) => {
    const text = err instanceof Error ? err.message : String(err)
    if (text === STOPPED) push({ id: uid(), kind: 'agent', text: '⏹ Stopped. Nothing was changed. Send a message when you are ready.' })
    else push({ id: uid(), kind: 'error', text, retry })
  }, [push])

  /* ---------- run history ---------- */
  const refreshLogs = useCallback(async () => {
    setLogsStatus('Loading…')
    try {
      const r = await api.logs(ref.current.settings)
      setRuns(r)
      setLogsStatus(r.length ? `${r.length} run(s)` : 'No runs yet. Every analyze, generate and convert is saved here.')
    } catch (e) {
      setRuns([])
      setLogsStatus('Could not load run history: ' + (e instanceof Error ? e.message : String(e)))
    }
  }, [])

  /* ---------- Stage 1: analyze the BRD ---------- */
  const analyze = useCallback(async (brdFile: File | null) => {
    const { settings, brdText } = ref.current
    const { signal, finish } = startWork('analyze')
    try {
      const data = await api.analyze(settings, { project: settings.project.trim(), screenType: settings.screenType, brdText, file: brdFile }, signal)
      finish(true)
      const questions = (data.questions || []).map((q) => (typeof q === 'string' ? { question: q } : q))
      set((p) => ({ ...p, stage: 'answers' }))
      push({ id: uid(), kind: 'questions', analysis: { summary: data.summary, questions }, locked: false, values: questions.map(() => '') })
    } catch (e) {
      finish(false)
      fail(e, { type: 'analyze' })
    } finally {
      refreshLogs()
    }
  }, [fail, push, refreshLogs, set, startWork])

  /* ---------- Stage 2/3: generate a screen (first version, or a change) ---------- */
  const generate = useCallback(async (refinement: string) => {
    const cur = ref.current
    const prev = cur.current >= 0 ? cur.versions[cur.current] : null
    const { signal, finish } = startWork(refinement ? 'change' : 'build')
    try {
      const answers = cur.answers.slice()
      if (cur.extraNotes) answers.push({ question: 'Extra notes from the user', answer: cur.extraNotes })
      const data = await api.generate(cur.settings, {
        project: cur.settings.project.trim(), screen_type: cur.settings.screenType, brd_text: cur.brdText, answers,
        typography_mode: cur.settings.typography, refinement: refinement || null,
        previous_html: refinement && prev ? prev.html : null,
      }, signal)
      const html = stripFences(data.html)
      if (!html) throw new Error('The model returned an empty screen.')
      finish(true)
      const v: Version = { run_id: data.run_id, html, checks: data.checks || [], seconds: data.time_seconds ?? data.seconds, note: refinement || 'First version' }
      set((p) => {
        const index = p.versions.length
        return { ...p, stage: 'built', versions: [...p.versions, v], current: index, msgs: [...p.msgs, { id: uid(), kind: 'version', index }] }
      })
      setTab('preview')
      if (ref.current.versions.length > 20) toast('Tip: start a new chat after many versions to keep things fast.')
    } catch (e) {
      finish(false)
      fail(e, { type: 'generate', refinement })
    } finally {
      refreshLogs()
    }
  }, [fail, refreshLogs, set, startWork, toast])

  /* ---------- the composer ---------- */
  const send = useCallback((text: string): boolean => {
    const cur = ref.current
    if (cur.stage === 'brd') {
      if (!text && !file) { toast('Paste the BRD text or attach a file.'); return false }
      if (!cur.settings.project.trim()) { toast('Enter a project name at the top.'); return false }
      const brdFile = file
      set((p) => ({ ...p, brdText: text, fileName: brdFile?.name }))
      push({ id: uid(), kind: 'user', text: text || '(BRD attached)', fileName: brdFile?.name })
      setFile(null)
      analyze(brdFile)
      return true
    }
    if (!text) return false
    if (cur.stage === 'answers') {
      set((p) => ({ ...p, extraNotes: (p.extraNotes + '\n' + text).trim() }))
      push({ id: uid(), kind: 'user', text },
        { id: uid(), kind: 'agent', text: "Noted, I'll use that too. Fill the questions above (or skip them) and click Generate screen." })
      return true
    }
    push({ id: uid(), kind: 'user', text })
    generate(text)
    return true
  }, [analyze, file, generate, push, set, toast])

  const attach = useCallback((f: File | null) => {
    if (!f) { setFile(null); return }
    if (ref.current.stage !== 'brd') { toast('Start a new chat to send another BRD.'); return }
    if (!/\.(pdf|docx|txt|md)$/i.test(f.name)) { toast('Please choose a PDF, DOCX or TXT file.'); return }
    if (f.size > 20 * 1024 * 1024) { toast('The file is bigger than 20 MB.'); return }
    setFile(f)
  }, [toast])

  const submitAnswers = useCallback((msgId: string, values: string[]) => {
    if (busy) return
    const msg = ref.current.msgs.find((m) => m.id === msgId)
    if (!msg || msg.kind !== 'questions') return
    const answers = msg.analysis.questions.map((q, i) => ({ question: q.question, answer: (values[i] || '').trim() }))
    patchMsg(msgId, { locked: true, values })
    set((p) => ({ ...p, answers }))
    push({ id: uid(), kind: 'user', text: `Answered ${answers.filter((a) => a.answer).length} of ${answers.length} questions. Build it.` })
    generate('')
  }, [busy, generate, patchMsg, push, set])

  const askChange = useCallback((text: string) => {
    if (busy) { toast('Wait for the agent to finish, or click ■ to stop.'); return }
    push({ id: uid(), kind: 'user', text })
    generate(text)
  }, [busy, generate, push, toast])

  const retry = useCallback((msgId: string, r: Retry) => {
    if (busy) return
    set((p) => ({ ...p, msgs: p.msgs.filter((m) => m.id !== msgId) }))
    if (r.type === 'analyze') analyze(null)
    else generate(r.refinement)
  }, [analyze, busy, generate, set])

  const stop = useCallback(() => ctrl.current?.abort(), [])

  /* ---------- versions ---------- */
  const showVersion = useCallback((i: number) => {
    set((p) => ({ ...p, current: i }))
    setTab('preview')
    setMobileView('output')
  }, [set])

  const approve = useCallback((i: number) => {
    const on = ref.current.approved !== i
    set((p) => ({ ...p, approved: on ? i : -1 }))
    toast(on ? `Version ${i + 1} approved` : 'Approval removed')
  }, [set, toast])

  /* ---------- Flutter (Phase 2) ---------- */
  const askFlutter = useCallback((i: number) => {
    const { project, screenType } = ref.current.settings
    const fileName = (project.trim() + '_' + screenType.split(' ')[0]).toLowerCase().replace(/[^a-z0-9]+/g, '_') + '.dart'
    push({ id: uid(), kind: 'flutterAsk', index: i, fileName, locked: false })
  }, [push])

  const convertFlutter = useCallback(async (msgId: string, i: number, name: string) => {
    if (busy) return
    patchMsg(msgId, { locked: true, fileName: name })
    const { signal, finish } = startWork('flutter')
    try {
      const data = await api.toFlutter(ref.current.settings, { html: ref.current.versions[i].html, file_name: name }, signal)
      finish(true)
      set((p) => ({ ...p, dart: { name, code: stripFences(data.dart_code ?? data.dart) } }))
      push({ id: uid(), kind: 'flutterReady', fileName: name })
      setTab('flutter')
      setMobileView('output')
    } catch (e) {
      finish(false)
      patchMsg(msgId, { locked: false })
      fail(e)
    } finally {
      refreshLogs()
    }
  }, [busy, fail, patchMsg, push, refreshLogs, set, startWork])

  /* ---------- settings, connection, new chat ---------- */
  const updateSettings = useCallback((patch: Partial<Settings>) => set((p) => ({ ...p, settings: { ...p.settings, ...patch } })), [set])

  // Check the backend whenever Demo mode or the API address changes.
  useEffect(() => {
    if (s.settings.demo) { setConn('demo'); refreshLogs(); return }
    setConn('checking')
    let alive = true
    api.logs(s.settings)
      .then(() => alive && setConn('ok'))
      .catch(() => alive && setConn('offline'))
      .finally(() => alive && refreshLogs())
    return () => { alive = false }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [s.settings.demo, s.settings.apiBase])

  const newChat = useCallback(() => {
    if (busy) { toast('Wait for the agent to finish first.'); return }
    setS(() => { const n = freshSession(ref.current.settings); ref.current = n; return n })
    setFile(null)
    setDraft('')
    setTab('preview')
    setMobileView('chat')
  }, [busy, toast])

  return {
    s,
    ui: { busy, draft, file, tab, device, mobileView, toastMsg, runs, logsStatus, conn },
    actions: {
      send, attach, submitAnswers, askChange, retry, stop, showVersion, approve, askFlutter, convertFlutter,
      updateSettings, newChat, refreshLogs, toast, setDraft, setTab, setDevice, setMobileView, patchMsg,
      /** Fill the message box with a sample BRD. */
      trySample(project: string, screenType: string, text: string) {
        if (ref.current.stage !== 'brd') { toast('Start a new chat to try another BRD.'); return }
        updateSettings({ project, screenType })
        setDraft(text)
      },
    },
  }
}

export type Studio = ReturnType<typeof useStudio>
