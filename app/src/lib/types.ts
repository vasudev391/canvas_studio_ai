// Shapes shared by the whole app. The API shapes match the backend routes in the README.

export type CheckStatus = 'pass' | 'fail' | 'warn'
export interface Check { name: string; status: CheckStatus; detail?: string }

export interface Question { question: string; suggestion?: string }
export interface Analysis { summary: string; questions: Question[] }

export interface Answer { question: string; answer: string }

/** One generated screen. Versions are never overwritten. */
export interface Version {
  run_id?: string
  html: string
  checks: Check[]
  seconds?: number | null
  note: string
}

export interface Run {
  run_id: string
  time?: string
  step: string
  project: string
  seconds?: number | null
  ok?: boolean
  error?: string
}

/** brd -> answers -> built */
export type Stage = 'brd' | 'answers' | 'built'
export type PlanName = 'analyze' | 'build' | 'change' | 'flutter'
export type TabId = 'preview' | 'code' | 'checks' | 'flutter' | 'history'
export type DeviceKind = 'phone' | 'tablet' | 'desktop'

/** What "Try again" on an error message should repeat. */
export type Retry = { type: 'analyze' } | { type: 'generate'; refinement: string }

/** Chat messages are plain data, so the whole chat can be saved and restored. */
export type ChatMsg =
  | { id: string; kind: 'welcome' }
  | { id: string; kind: 'restored' }
  | { id: string; kind: 'user'; text: string; fileName?: string }
  | { id: string; kind: 'agent'; text: string }
  | { id: string; kind: 'questions'; analysis: Analysis; locked: boolean; values: string[] }
  | { id: string; kind: 'working'; plan: PlanName; startedAt: number }
  | { id: string; kind: 'worked'; plan: PlanName; seconds: number }
  | { id: string; kind: 'version'; index: number }
  | { id: string; kind: 'flutterAsk'; index: number; fileName: string; locked: boolean }
  | { id: string; kind: 'flutterReady'; fileName: string }
  | { id: string; kind: 'error'; text: string; retry?: Retry }

export interface Settings {
  demo: boolean
  apiBase: string
  project: string
  screenType: string
  typography: 'standard' | 'compact'
}

export interface GeneratePayload {
  project: string
  screen_type: string
  brd_text: string
  answers: Answer[]
  typography_mode: string
  refinement: string | null
  previous_html: string | null
}
export interface GenerateResult { html: string; checks?: Check[]; time_seconds?: number; seconds?: number; run_id?: string }
export interface FlutterResult { dart_code?: string; dart?: string; run_id?: string }
