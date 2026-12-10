// Talks to the backend, or to the demo data when Demo mode is on.
import { demo } from './demo'
import type { Analysis, FlutterResult, GeneratePayload, GenerateResult, Run, Settings } from './types'
import { STOPPED } from './util'

const TIMEOUT_MS = 5 * 60 * 1000 // Qwen can be slow: wait up to 5 minutes

async function callApi<T>(base: string, path: string, init: RequestInit, signal: AbortSignal): Promise<T> {
  const root = base.replace(/\/+$/, '')
  const ctrl = new AbortController()
  const timer = setTimeout(() => ctrl.abort('timeout'), TIMEOUT_MS)
  const onStop = () => ctrl.abort('user')
  signal.addEventListener('abort', onStop, { once: true })
  let res: Response
  try {
    res = await fetch(root + path, { ...init, signal: ctrl.signal })
  } catch {
    throw new Error(
      ctrl.signal.reason === 'user' ? STOPPED
        : ctrl.signal.aborted ? 'The server took more than 5 minutes. Try again, or check the Qwen server.'
        : `I can't reach the backend at ${root}. Is the backend running? Or switch on Demo mode at the top.`,
    )
  } finally {
    clearTimeout(timer)
    signal.removeEventListener('abort', onStop)
  }
  let data: unknown = null
  try { data = await res.json() } catch { /* not JSON */ }
  if (!res.ok) {
    const d = data && typeof data === 'object' ? ((data as Record<string, unknown>).detail ?? (data as Record<string, unknown>).error) : null
    throw new Error(d ? `Server error: ${typeof d === 'string' ? d : JSON.stringify(d)}` : `Server error ${res.status}`)
  }
  return data as T
}

const postJson = (body: unknown): RequestInit => ({
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify(body),
})

export interface AnalyzeInput { project: string; screenType: string; brdText: string; file: File | null }

export const api = {
  analyze(s: Settings, input: AnalyzeInput, signal: AbortSignal): Promise<Analysis> {
    if (s.demo) return demo.analyze(input, signal)
    const body = new FormData()
    body.append('project', input.project)
    body.append('screen_type', input.screenType)
    body.append('brd_text', input.brdText)
    if (input.file) body.append('file', input.file)
    return callApi(s.apiBase, '/api/analyze-brd', { method: 'POST', body }, signal)
  },
  generate(s: Settings, p: GeneratePayload, signal: AbortSignal): Promise<GenerateResult> {
    return s.demo ? demo.generate(p, signal) : callApi(s.apiBase, '/api/generate-ui', postJson(p), signal)
  },
  toFlutter(s: Settings, p: { html: string; file_name: string }, signal: AbortSignal): Promise<FlutterResult> {
    return s.demo ? demo.toFlutter(p, s.project, signal) : callApi(s.apiBase, '/api/to-flutter', postJson(p), signal)
  },
  async logs(s: Settings): Promise<Run[]> {
    if (s.demo) return demo.logs()
    const data = await callApi<Run[] | { runs?: Run[] }>(s.apiBase, '/api/logs', {}, new AbortController().signal)
    return Array.isArray(data) ? data : data.runs ?? []
  },
}
