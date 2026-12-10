// DEMO DATA: used only when "Demo mode" is on, so the studio can be shown
// before the backend and Qwen are ready.
import type { Analysis, FlutterResult, GeneratePayload, GenerateResult, Run } from './types'
import { isInsurance, wait } from './util'
import type { AnalyzeInput } from './api'

export const SAMPLES = {
  eva: {
    project: 'EVA', type: 'Report screen',
    text: 'EVA Valuation Report\nThe partner wants to see the valuation of a client portfolio on a given date.\nShow: total current value, invested amount, absolute gain and XIRR.\nShow scheme-wise holdings with units, NAV and current value.\nFilters: valuation date, asset class (Equity, Debt, Hybrid).\nThe partner can download the report as PDF and share it.',
  },
  ins: {
    project: 'Insurance Desk', type: 'Report screen',
    text: 'Insurance Desk Policy Report\nShow all policies of a client grouped by type (Life, Health, Motor).\nFor each policy: insurer, policy number, sum assured, premium, due date and status.\nHighlight policies with premium due in the next 30 days.\nFilter by policy type and status. Allow export to Excel.',
  },
}

/** Quick change ideas shown under the newest version (one click = one change request). */
export const QUICK = {
  eva: ['Add a search bar for schemes', 'Add a small trend chart above holdings', 'Show gain % in the summary cards', 'Add an empty state for no holdings'],
  ins: ['Add a search bar for policies', 'Add a "Renew now" button on due policies', 'Group policies under Life / Health / Motor headings', 'Add an empty state for no policies'],
}

// Run history in Demo mode lives in memory only.
const localLogs: Run[] = []
function demoLog(step: string, project: string, seconds: number) {
  const r: Run = { run_id: 'run_' + Date.now().toString(36), time: new Date().toISOString(), step, project, seconds, ok: true }
  localLogs.push(r)
  return r.run_id
}

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!)

export const demo = {
  async logs(): Promise<Run[]> {
    return localLogs.slice().reverse()
  },

  async analyze(form: AnalyzeInput, signal: AbortSignal): Promise<Analysis> {
    await wait(2400, signal)
    demoLog('analyze-brd', form.project, 2.4)
    return isInsurance(form.brdText + form.project + (form.file?.name ?? ''))
      ? {
          summary: "A report listing a client's insurance policies by type, with premium due dates, status and export to Excel.",
          questions: [
            { question: 'Group policies in tabs (Life / Health / Motor) or one list with a filter?', suggestion: 'Tabs' },
            { question: 'How should "premium due in 30 days" be highlighted?', suggestion: 'Orange chip on the card' },
            { question: 'Which 3 numbers go in the summary cards at the top?', suggestion: 'Sum assured, annual premium, due soon' },
            { question: 'Should filters open in a bottom sheet?', suggestion: 'Yes' },
          ],
        }
      : {
          summary: 'A valuation report for a client portfolio on a chosen date: totals (value, invested, gain, XIRR), scheme-wise holdings, filters and PDF download.',
          questions: [
            { question: 'Which 3 numbers go in the summary cards at the top?', suggestion: 'Current value, invested, XIRR' },
            { question: 'Show holdings as cards or as a table?', suggestion: 'Cards' },
            { question: 'Should the date and asset filters open in a bottom sheet?', suggestion: 'Yes' },
            { question: 'Where should the Download PDF action go?', suggestion: 'Top-right of the header' },
            { question: 'Show gain in green/red, or a neutral colour?', suggestion: 'Green / red' },
          ],
        }
  },

  async generate(p: GeneratePayload, signal: AbortSignal): Promise<GenerateResult> {
    const secs = p.refinement ? 1.9 : 2.6
    await wait(secs * 1000, signal)
    const html = buildDemoScreen(isInsurance(p.brd_text + p.project), p.refinement, p.typography_mode)
    const run_id = demoLog(p.refinement ? 'generate-ui (change)' : 'generate-ui', p.project, secs)
    return {
      html: '```html\n' + html + '\n```', // fenced on purpose, to exercise stripFences()
      run_id,
      time_seconds: secs,
      checks: [
        { name: 'Font sizes 16 / 14 / 12 px', status: 'pass', detail: 'Only 16px, 14px and 12px found.' },
        { name: '3-column grid', status: 'pass', detail: 'Summary cards use a 3-column grid.' },
        { name: 'Bottom sheet for filters', status: 'pass', detail: 'Found .bottom-sheet element.' },
        { name: 'No external assets', status: 'pass', detail: 'No CDN fonts, scripts or images.' },
        p.refinement
          ? { name: 'NJ colours only', status: 'pass', detail: 'All colours are in the NJ palette.' }
          : { name: 'NJ colours only', status: 'warn', detail: '1 colour (#fafafa) is close to, but not in, the NJ palette.' },
      ],
    }
  },

  async toFlutter(p: { html: string; file_name: string }, project: string, signal: AbortSignal): Promise<FlutterResult> {
    await wait(1900, signal)
    const run_id = demoLog('to-flutter', project, 1.9)
    const cls = p.file_name.replace('.dart', '').split('_').filter(Boolean).map((w) => w[0].toUpperCase() + w.slice(1)).join('')
    return { run_id, dart_code: `// ${p.file_name} (demo output - real code comes from Qwen in Phase 2)
import 'package:flutter/material.dart';

class ${cls} extends StatelessWidget {
  const ${cls}({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Report', style: TextStyle(fontSize: 16))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: const [
              _SummaryCard(label: 'Value', value: '₹12.4L'),
              _SummaryCard(label: 'Invested', value: '₹9.8L'),
              _SummaryCard(label: 'XIRR', value: '14.2%'),
            ],
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}
` }
  },
}

/** The fake "generated" screen. Follows the validator rules: 16/14/12px, 3-col grid, bottom sheet, no external assets. */
function buildDemoScreen(isIns: boolean, refinement: string | null, typo: string) {
  const title = isIns ? 'Policy Report' : 'Valuation Report'
  const cards = isIns
    ? [['Sum assured', '₹1.2Cr'], ['Premium / yr', '₹86,400'], ['Due soon', '2']]
    : [['Current value', '₹12.4L'], ['Invested', '₹9.8L'], ['XIRR', '14.2%']]
  const rows: [string, string, string, string, boolean][] = isIns
    ? [
        ['Term Life Plus', 'Life · Policy 4521', '₹1,00,00,000', 'Due 18 Dec', true],
        ['Family Health Shield', 'Health · Policy 8830', '₹10,00,000', 'Due 2 Jan', true],
        ['Car Secure', 'Motor · Policy 1290', '₹6,50,000', 'Active', false],
      ]
    : [
        ['Bluechip Equity Fund', 'Equity · 412.5 units · NAV 98.2', '₹40,507', '+18.4%', false],
        ['Short Term Debt Fund', 'Debt · 1,020 units · NAV 31.4', '₹32,028', '+6.1%', false],
        ['Balanced Advantage Fund', 'Hybrid · 655 units · NAV 52.7', '₹34,518', '-1.2%', true],
      ]
  const big = typo === 'compact' ? 14 : 16
  const banner = refinement ? `<div class="note">Changed: ${esc(refinement)}</div>` : ''
  const cls = (r: (typeof rows)[number]) => (isIns ? (r[4] ? 'due' : 'up') : r[4] ? 'down' : 'up')
  return `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<style>
  body{margin:0;font-family:"Segoe UI",Arial,sans-serif;font-size:14px;color:#1d2433;background:#f3f5f9}
  .bar{background:#0b2e59;color:#fff;padding:34px 16px 14px;display:flex;align-items:center;justify-content:space-between}
  .bar h1{font-size:${big}px;margin:0}
  .bar button{background:none;border:1px solid #ffffff66;color:#fff;border-radius:6px;font-size:12px;padding:4px 8px}
  .filters{display:flex;gap:8px;padding:12px 16px}
  .chip{background:#fff;border:1px solid #d9dee7;border-radius:99px;padding:4px 12px;font-size:12px}
  .grid{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;padding:0 16px}
  .card{background:#fff;border-radius:10px;padding:10px;border:1px solid #d9dee7}
  .card small{display:block;font-size:12px;color:#5b6475}
  .card b{font-size:${big}px;color:#0b2e59}
  h2{font-size:${big}px;margin:16px 16px 8px}
  .row{background:#fff;margin:0 16px 8px;border-radius:10px;padding:12px;border:1px solid #d9dee7;display:flex;justify-content:space-between;gap:8px}
  .row .n{font-size:14px;font-weight:600}.row .s{font-size:12px;color:#5b6475}
  .row .v{text-align:right;font-size:14px;font-weight:600}
  .up{color:#1b7f4b;font-size:12px}.down{color:#c62828;font-size:12px}.due{color:#f28c28;font-size:12px}
  .note{margin:12px 16px 0;background:#fff4e8;border-left:4px solid #f28c28;padding:8px;font-size:12px;border-radius:6px}
  .bottom-sheet{position:fixed;left:0;right:0;bottom:0;background:#fff;border-radius:16px 16px 0 0;box-shadow:0 -4px 16px #0b2e5926;padding:12px 16px 20px;transform:translateY(100%);transition:transform .25s}
  .bottom-sheet.open{transform:none}
  .bottom-sheet h3{font-size:${big}px;margin:4px 0 10px}
  .opt{display:block;padding:10px 0;border-bottom:1px solid #d9dee7;font-size:14px}
  .apply{width:100%;margin-top:12px;background:#0b2e59;color:#fff;border:0;border-radius:8px;padding:10px;font-size:14px}
</style></head>
<body>
  <div class="bar"><h1>${title}</h1><button>${isIns ? 'Export' : 'PDF'}</button></div>
  ${banner}
  <div class="filters"><button class="chip" onclick="document.getElementById('bs').classList.add('open')">${isIns ? 'All types ▾' : '09 Dec 2026 ▾'}</button><button class="chip" onclick="document.getElementById('bs').classList.add('open')">${isIns ? 'Status ▾' : 'All assets ▾'}</button></div>
  <div class="grid">${cards.map((c) => `<div class="card"><small>${c[0]}</small><b>${c[1]}</b></div>`).join('')}</div>
  <h2>${isIns ? 'Policies' : 'Holdings'}</h2>
  ${rows.map((r) => `<div class="row"><div><div class="n">${r[0]}</div><div class="s">${r[1]}</div></div><div class="v">${r[2]}<br><span class="${cls(r)}">${r[3]}</span></div></div>`).join('')}
  <div class="bottom-sheet" id="bs"><h3>Filter</h3>
    ${(isIns ? ['Life', 'Health', 'Motor'] : ['Equity', 'Debt', 'Hybrid']).map((o) => `<label class="opt"><input type="checkbox" checked> ${o}</label>`).join('')}
    <button class="apply" onclick="document.getElementById('bs').classList.remove('open')">Apply</button></div>
</body></html>`
}
