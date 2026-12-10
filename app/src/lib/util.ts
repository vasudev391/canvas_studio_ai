let counter = 0
/** Short unique id for chat messages. */
export const uid = () => `m${Date.now().toString(36)}${(counter++).toString(36)}`

/** Remove ```html ... ``` fences the model sometimes adds (rule from the spec). */
export const stripFences = (t: unknown) =>
  String(t ?? '').replace(/^\s*```[a-zA-Z]*\s*\n?/, '').replace(/\n?```\s*$/, '').trim()

export function download(name: string, text: string, type: string) {
  const url = URL.createObjectURL(new Blob([text], { type }))
  const a = document.createElement('a')
  a.href = url
  a.download = name
  a.click()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

export const isInsurance = (t: string) => /insurance|policy/i.test(t)

/** Error used when the person clicks Stop. */
export const STOPPED = 'Stopped. Send a message when you are ready.'

/** A pause that the Stop button can cancel (used by Demo mode). */
export const wait = (ms: number, signal: AbortSignal) =>
  new Promise<void>((resolve, reject) => {
    const t = setTimeout(resolve, ms)
    signal.addEventListener('abort', () => { clearTimeout(t); reject(new Error(STOPPED)) }, { once: true })
  })
