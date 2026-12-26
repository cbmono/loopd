// loopd — the three mods, in one hooks module Claude Code runs IN-PROCESS in every session
// that loads the plugin. Each is an on/off switch in `/config` (the plugin's `userConfig`,
// read off register's `options` and from nowhere else), default ON:
//
//   · usage  — what this session spent, written to the plugin store after every turn under
//              `loopd.usage.<session id>`, and `loopd.usage.<session id>.ended` at session end.
//              Core's plugin/scripts/session-usage.sh reads that record before the transcript.
//   · pane   — `/pane`, a pane beside the transcript drawing this bundle's board from
//              `.loopd/SNAPSHOT.json`, its numbers from the status line's `.loopd/counts.json`
//              (operator mode: projects by folder slug, with Answer
//              questions, Refresh and Close Pane), or — `paneMode:
//              simple` — an inbox of open questions, stuck tasks and progress read from the
//              task documents, every button one slash command.
//   · signal — a role agent's session tells the project-manager's session that its turn is
//              over, the moment it is over, instead of step 4 finding out at the next tick.
//
// Observe only: every hook hands the event on unchanged. None of the three calls a model,
// decides a permission, starts a process, reaches the network or the environment, writes a
// file, or walks up from the cwd — tests/mods.test.sh in cbmono/loopd asserts each absence on
// this source, so none of those is spelled here even as a call. The pane's one outward action
// is a clipboard write in copyRef(), on a press, of a slug, a NEEDS YOU row's
// `<slug>/<task file stem>`, its reply token or the all-at-once span, and nothing else.
// What it reads, exactly, is hooks/MODS.md → "What it reads", and that harness asserts every
// path literal below is in it.
//
// Until 2026-10-28 these were three companion plugins (loopd-mod-usage, loopd-mod-pane,
// loopd-mod-signal); MIGRATION.md says how to uninstall those. Their kit tests ship beside
// this file under hooks/tests/ — `claude plugin test plugin` runs them.

// ======================================================================== shared helpers
const CONFIG = 'instance.config.json'

function num(v: unknown): number {
  return typeof v === 'number' && isFinite(v) && v >= 0 ? Math.floor(v) : 0
}
async function cwdOf($: any): Promise<string> {
  let cwd: unknown = null
  try { cwd = await $.session.cwd() } catch { cwd = null }
  const s = raw(cwd).replace(/\/+$/, '')
  return s.startsWith('/') ? s : ''
}
async function exists($: any, path: string): Promise<boolean> {
  try { return (await $.fs.exists(path)) === true } catch { return false }
}
async function sessionId($: any): Promise<string> {
  let id: unknown = null
  try { id = await $.session.id() } catch { id = null }
  return raw(id)
}
// A string as given, or ''. The pane's `str` below cleans for the terminal; this one does not.
function raw(v: unknown): string { return typeof v === 'string' ? v : '' }

// ======================================================================== usage
// Request-level usage (turn.step results) is the primary source; the turn's own totals on
// turn.complete are the fallback for a turn whose steps carried none, never a second count.
type Usage = {
  input_tokens?: unknown
  output_tokens?: unknown
  cache_read_input_tokens?: unknown
  cache_creation_input_tokens?: unknown
  model?: unknown
}

type UsageRecord = {
  input: number
  output: number
  cacheRead: number
  cacheWrite: number
  requests: number
  turns: number
  ms: number
  model: string | null
  tools: { [name: string]: number }
  toolErrors: number
}

const acc: UsageRecord = {
  input: 0, output: 0, cacheRead: 0, cacheWrite: 0,
  requests: 0, turns: 0, ms: 0, model: null, tools: {}, toolErrors: 0,
}
let stepUsageThisTurn = false

function add(u: unknown): boolean {
  if (!u || typeof u !== 'object') return false
  const usage = u as Usage
  acc.input += num(usage.input_tokens)
  acc.output += num(usage.output_tokens)
  acc.cacheRead += num(usage.cache_read_input_tokens)
  acc.cacheWrite += num(usage.cache_creation_input_tokens)
  acc.requests += 1
  if (typeof usage.model === 'string' && usage.model) acc.model = usage.model
  return true
}

// Without a session id there is no key, and a record under a made-up key would be a
// number nothing can attribute — so nothing is written.
async function save($: any, ended: boolean, knownId?: unknown): Promise<void> {
  let id: unknown = typeof knownId === 'string' && knownId ? knownId : null
  if (!id) { try { id = await $.session.id() } catch { id = null } }
  if (typeof id !== 'string' || !id) return
  await $.store.set('loopd.usage.' + id, { ...acc, tools: { ...acc.tools } })
  if (ended) await $.store.set('loopd.usage.' + id + '.ended', true)
}

// session.start: one line, and only where somebody can see it: a `claude -p` or `--bg`
// session has no surface, and a line there would reach the transcript instead.
function usageStart($: any, e: any): void {
  if (e && e.isInteractive === true) {
    $.ui.log('recording this session\'s usage in the plugin store as loopd.usage.<session id>')
  }
}
// turn.complete: count the turn, then write the record.
async function usageTurn($: any, e: any): Promise<void> {
  acc.turns += 1
  acc.ms += num(e ? e.durationMs : 0)
  if (!stepUsageThisTurn) add(e ? e.usage : null)
  stepUsageThisTurn = false
  await save($, false)
}

function registerUsage(on: any) {
  on('turn.step', async function* ($: any, e: any, next: any) {
    const result = yield* next(e)
    if (result && add(result.usage)) stepUsageThisTurn = true
    return result
  })

  // A gating hook: if this one throws, the call still goes through (fail open).
  on('tool.call', async ($: any, e: any, next: any) => {
    const result = await next(e)
    const name = e && typeof e.tool === 'string' && e.tool ? e.tool : 'unknown'
    acc.tools[name] = (acc.tools[name] || 0) + 1
    if (result && result.isError === true) acc.toolErrors += 1
    return result
  }).catch(($: any, e: any, next: any) => next(e))

  // session.end carries the ending session's id itself (measured 2026-10-09, 2.1.293).
  on('session.end', async ($: any, e: any, next: any) => {
    await save($, true, e ? e.sessionId : null)
    return next(e)
  })
}

// ======================================================================== pane
// TWO MODES, decided by the `paneMode` userConfig field alone (register's `options`):
// operator — the fourth renderer over `.loopd/SNAPSHOT.json` (docs/conventions.md §11), with
// Answer Questions, Refresh and Close Pane, projects named by folder slug, never title;
// simple — an inbox of open questions, stuck tasks and progress, read from the task
// documents, every button one slash command. Untrusted text and types: every string through
// clean(), every number through toint(); a name may be cut to the pane's width, a number
// never is (conventions 11d, 11e).
const PANE = 'loopd-board'
const COMMAND = 'pane'
const TITLE = 'loopd board'
const SNAPSHOT = '.loopd/SNAPSHOT.json'
// AB_COUNTS: the status line writes it on every redraw, so these numbers are the bar's.
const COUNTS = '.loopd/counts.json'
// AB_METRICS; schema: docs/metrics.md
const METRICS = '.loopd/METRICS.json'
const METRICS_VERSION = 8
const METRICS_READS = [2, 3, 4, 5, 6, 7, METRICS_VERSION]
// AB_METRICS_RUN: metrics.sh's run lock, taken over after LOCK_MS, and refresh-state.sh's failure marker
const METRICS_LOCK = '.loopd/.metrics-run/lock'
const METRICS_FAILED = '.loopd/.metrics-run/failed'
// A Refresh in the Metrics view: one store record per bundle; refresh-state.sh writes `served` before its run
const METRICS_SERVED = '.loopd/.metrics-run/served'
const REFRESH_KEY = 'loopd.metrics.refresh.'
const REQUESTED = 'refresh requested — the next session turn computes it'
// A Refresh in the Projects view: one store record per bundle; `refresh-merged.sh --force` leaves `served` (<at>) or `failed` (<at> <reason>)
const QUEUE_KEY = 'loopd.awaiting.refresh.'
const QUEUE_SERVED = '.loopd/.merged-read/served'
const QUEUE_FAILED = '.loopd/.merged-read/failed'
const QUEUE_ASKED = 'refresh requested — the next session turn rebuilds the queue'
const QUEUE_TICK = 'refresh: a tick holds the lock — the tick rebuilds the queue'
const QUEUE_OFF = 'refresh: the queue is off'
const QUEUE_NO_BOARD = 'refresh: no board, so nothing serves it'
const LOCK_MS = 600000
const PANE_GROUPS = 16
const PANE_ROWS = 40
const PANE_LABEL = 40
const PANE_VALUE = 120
const HEADLINE = [
  ['delegation_share', 'delegation', 'Delegation'],
  ['tokens_per_merged_pr', 'tokens', 'Tokens per merged PR'],
  ['idle_tick_spend', 'idle_tick_spend', 'Idle-tick spend'],
  ['top_block_cause', 'blocked_by_cause', 'Top block cause'],
  ['self_merge_rate', 'self_merge', 'Self-merge rate'],
] as const
// The version /loopd:init last stamped (`$AB_DIR/seed-base/VERSION`); the plugin root is not readable from here.
const STAMPED = '.loopd/seed-base/VERSION'
// THE MARK, the welcome banner's and the pane's: `indent|pink|blue` a row, split by position,
// not glyph — row 1's first `▄` is the gate and the rest is tube. session-banner.sh reads this
// very line, so it stays one line in this shape. The two pink spans are the whole point and
// there are never more: the gate on the top edge and the `◀━` exit arrow. Every pink pixel is
// a decision waiting. `◀━` needs a true monospace font or the rows shear; checked by eye.
const LOGO_ROWS = ['   |▄|▄▄▄', '|◀━|▐    ▌', '  ||▝▄▄▄▄▘']
// Each glyph of the mark as a path in a cell 2 wide and 4 high, for the desktop app's Svg.
const MARK_CELLS: Record<string, string> = {
  '▄': 'm0 2h2v2h-2z', '▐': 'm1 0h1v4h-1z', '▌': 'h1v4h-1z', '▝': 'm1 0h1v2h-1z', '▘': 'h1v2h-1z',
  '━': 'm0 1.7h2v.6h-2z', '◀': 'm2 .8v2.4l-2-1.2z',
}
const WORDS = ['working', 'idle', 'dead']
const POLL_MS = 5000
const NOTE_MS = 10000
const WIDTH = 45        // the operator layout's width where the surface names no bodyColumns
const PAD = 2           // the operator pane's padding, left and right; every row is drawn inside it
const BAR = 10          // progress-bar cells, whatever the task count
const ROW_LINES = 3     // a wrapped row's most lines, every section alike; the last is cut
const VIEW_LINES = 2
const BUTTON_LINES = 5
const BANNER_MIN_ROWS = 20
// write-snapshot.sh's verb set, minus nothing: the pane names the verb, never the reason.
const VERBS = ['approve', 'answer', 'merge', 'unblock', 'close'] as const
const ANSWER = 'loopd:answer'
const NEW_PROJECT = 'loopd:new-project'
const UPDATE = 'loopd:update'
const DISPATCH_CMD = '/loopd:dispatch'
// The simple mode's whole walk. The list and read calls below are derived from these two
// globs, so MODS.md's declaration of them is the declaration of the walk.
const TASK_DOCS = 'projects/*/tasks/*.md'
const PROJECT_DOC = 'projects/*/project.md'
const [PROJECTS_DIR, , TASKS_DIR, TASK_GLOB = ''] = TASK_DOCS.split('/')
const PROJECT_FILE = PROJECT_DOC.split('/')[2]
const TASK_SUFFIX = TASK_GLOB.slice(1)
let MODE: 'operator' | 'simple' = 'operator'

type Kind = 'unread' | 'not-bundle' | 'off' | 'malformed' | 'ok'

type Task = {
  id: string
  ref: string            // `id` as the snapshot gave it, uncleaned: what a copy takes, if it passes okRef()
  title: string
  status: string
  assignee: string
  pr_mergeable: string
  awaiting: string
  open_questions: number
  prs: Pr[]
}
type Pr = { label: string; url: string }
type Project = {
  slug: string
  ref: string
  title: string
  status: string
  awaiting_close: boolean
  closable: boolean
  phase_done: number
  phase_total: number
  mine: boolean          // write-snapshot.sh's task-owner.sh verdict; absent (an older snapshot) is mine
  owner: string
  tasks: Task[]
}
type Need = { verb: string; slug: string; task: string; decision: string }
type Board = {
  group: string
  generated_at: string
  projects: number
  tasks: number
  rows: Project[]
  items: Need[] | null     // null: a snapshot written before awaiting_items, or with the queue off
  itemsUnknown: boolean    // awaiting_items is null: AWAITING.md could not be read (D7)
  refreshed: string        // awaiting_refreshed_at: the last tick's render of AWAITING.md, ISO or 'never'; '' when absent or unshaped
  updated: string          // awaiting_updated_at: the last out-of-tick render, ISO; '' when absent or unshaped
}
type N = number | null     // null is drawn `?`
type Counts = {
  state: 'absent' | 'unreadable' | 'ok'
  mtimeMs: number
  in_progress: N; in_review: N; working: N; idle: N; dead: N; tick: N; need_you: N
  // In-session (Agent-tool) subagents whose transcript moved lately: `claude agents` never
  // lists them, so `working` above leaves them out. Display only: drawn, never a slot.
  in_session: number
  in_session_agents: { type: string; description: string }[]
  queue: string
  tasks: Record<string, string> | null
  status: Record<string, string> | null   // task path → in-progress | in-review, off the task documents
  owner: Record<string, string> | null    // task path → the login of its other owner (empty: unread), by the rule in counts.sh; null: a writer before task_owner
  written_at: string
  plugin_version: string   // the plugin whose status line wrote the file; '' when absent or not x.y.z
  latest_version: string   // the marketplace's, as the banner's update check last saw it; '' likewise
}
type Metrics = {
  state: 'unread' | 'absent' | 'malformed' | 'ok'
  path: string
  mtimeMs: number
  detail: string
  generated_at: string
  computing: boolean
  request: string          // the pending Refresh's line: REQUESTED or a failed run's; '' otherwise
  groups: { label: string; rows: { label: string; value: string; stale: boolean }[] }[]
  paneNote: string
}
const NO_METRICS: Metrics = { state: 'unread', path: '', mtimeMs: -1, detail: '', generated_at: '', computing: false, request: '', groups: [], paneNote: '' }
const NO_COUNTS: Counts = { state: 'absent', mtimeMs: -1, in_progress: null, in_review: null, working: null, idle: null, dead: null, tick: null, need_you: null, in_session: 0, in_session_agents: [], queue: '', tasks: null, status: null, owner: null, written_at: '', plugin_version: '', latest_version: '' }
const SEMVER = /^\d+\.\d+\.\d+$/
const TASK_KEY = /^projects\/([^/]+)\/tasks\/([^/]+)\.md$/

// Module state. A reload starts it over, and the next poll or /pane fills it again.
let kind: Kind = 'unread'
let board: Board | null = null
let detail = ''          // the one line a non-ok kind shows
let mtimeMs = -1         // the snapshot's mtime at the last read; -1 = never read
let counts: Counts = NO_COUNTS
let view: 'projects' | 'metrics' = 'projects'
let metrics: Metrics = NO_METRICS
let asked = ''           // the `at` of this pane's last Refresh request; '' once a METRICS.json at least as new is read
let queueAsked = ''      // the `at` of this pane's last Projects-view Refresh; '' once served or failed
let queueLine = ''       // QUEUE_ASKED, QUEUE_TICK or `refresh failed: …`; '' once served or a newer AWAITING.json is read
let reads = 0            // how many times the file was actually read (the poll skips an unchanged one)
let timer: { cancel: () => void } | null = null
let answerQueued = false
let note = ''            // the info line: a copy's result or a refused Answer; replaced by the next, cleared by a re-read
let noteAt = NaN         // the clock when `note` was set; it is drawn for NOTE_MS after
let shownAge = ''        // the age text last drawn; the poll redraws when it would change
let open = false         // a /pane placed the pane and no ui.close has fired since
let brand = { version: '', org: '' }   // read on open and Refresh: neither changes between stamps
let brandAt = ''

// ---------------------------------------------------------------- untrusted input
// The TERMINAL sink's one sanitising point: drop
// every code point in Unicode general category C (ESC, the bidi overrides, surrogates…),
// turn whitespace controls into one space, collapse runs. One rule, not a blocklist.
// The property escape is tried once; an engine without it gets the C0/C1/format fallback.
// Both are built from STRINGS, double-escaped, so this source stays ASCII: a raw U+2028 in
// a regex literal is a line terminator to the parser and ends the literal early.
let CAT_C: RegExp
try { CAT_C = new RegExp('\\p{C}', 'gu') } catch {
  CAT_C = new RegExp('[\\u0000-\\u001f\\u007f-\\u009f\\u00ad\\u200b-\\u200f\\u2028-\\u202e\\u2060-\\u2064\\u2066-\\u206f\\ufeff\\ufff9-\\ufffb]', 'g')
}
function clean(v: unknown): string {
  const s = typeof v === 'string' ? v : (v === null || v === undefined ? '' : String(v))
  return s.replace(/[\t\n\r\f\v]/g, ' ').replace(CAT_C, '').replace(/ {2,}/g, ' ').trim()
}

// Every number off the snapshot goes through here — a `"tasks": "many"` is 0, not a throw.
// Never truncated downstream: the caller prints String(n) whole.
function toint(v: unknown): number {
  if (typeof v === 'number' && isFinite(v)) return Math.max(0, Math.floor(v))
  if (typeof v === 'string' && /^[0-9]+$/.test(v.trim())) return parseInt(v.trim(), 10)
  return 0
}
function str(v: unknown): string { return typeof v === 'string' ? clean(v) : '' }
function obj(v: unknown): Record<string, unknown> | null {
  return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : null
}
function arr(v: unknown): unknown[] { return Array.isArray(v) ? v : [] }
// The url becomes an OSC 8 target, so only printable ASCII with no space gets through.
function pr(v: unknown): Pr {
  const o = obj(v) || {}
  const url = typeof o.url === 'string' && /^https?:\/\/[!-~]+$/.test(o.url) ? o.url : ''
  return { label: (str(o.repo).split('/').pop() || '?') + '#' + (toint(o.number) || '?'), url }
}
// task-owner.sh's valid_user(): a value of any other shape is drawn as no tag at all.
function login(v: unknown): string { const s = str(v); return s.length <= 39 && /^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$/.test(s) ? s : '' }

// Presentation over the parsed JSON: shape it once, cleanly, so the render hook is a pure
// function of `board`. Nothing here is derived from the bundle — only from the snapshot.
function shape(json: unknown): Board | null {
  const top = obj(json)
  if (!top) return null
  const counts = obj(top.counts) || {}
  const rows: Project[] = []
  for (const p of arr(top.projects)) {
    const po = obj(p)
    if (!po) continue
    const pp = obj(po.phase_progress) || {}
    const tasks: Task[] = []
    for (const t of arr(po.tasks)) {
      const to = obj(t)
      if (!to) continue
      tasks.push({
        id: str(to.id), ref: raw(to.id), title: str(to.title), status: str(to.status), assignee: str(to.assignee),
        pr_mergeable: str(to.pr_mergeable), awaiting: str(to.awaiting),
        open_questions: toint(to.open_questions), prs: arr(to.prs).map(pr),
      })
    }
    rows.push({
      slug: str(po.slug), ref: raw(po.slug), title: str(po.title), status: str(po.status),
      awaiting_close: po.awaiting_close === true,
      // A snapshot older than closeAfterDays has no `closable`: its awaiting_close said the same.
      closable: typeof po.closable === 'boolean' ? po.closable : po.awaiting_close === true,
      phase_done: toint(pp.done), phase_total: toint(pp.total), mine: po.mine !== false, owner: login(po.owner), tasks,
    })
  }
  const items = Array.isArray(top.awaiting_items) ? top.awaiting_items.map(i => {
    const io = obj(i) || {}
    const d = raw(io.decision)
    return { verb: str(io.verb), slug: raw(io.slug), task: raw(io.task), decision: /^D[0-9]+$/.test(d) ? d : '' }
  }) : null
  return {
    group: str(top.group), generated_at: str(top.generated_at),
    projects: toint(counts.projects), tasks: toint(counts.tasks),
    rows, items, itemsUnknown: top.awaiting_items === null,
    refreshed: top.awaiting_refreshed_at === 'never' || (typeof top.awaiting_refreshed_at === 'string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(top.awaiting_refreshed_at)) ? top.awaiting_refreshed_at : '',
    updated: typeof top.awaiting_updated_at === 'string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(top.awaiting_updated_at) ? top.awaiting_updated_at : '',
  }
}

// One counted row per item, but a run of one project's decision reviews once — counts.sh's ab_need_you.
function collapse(items: Need[]): Need[] {
  const out: { it: Need; run: boolean }[] = []
  for (const it of items) {
    const prev = out[out.length - 1], dec = it.verb === 'review' && !it.task && !!it.slug && !!it.decision
    if (!(dec && prev && prev.run && prev.it.slug === it.slug)) out.push({ it, run: dec })
  }
  return out.map(x => x.it)
}

function nint(v: unknown): N { return typeof v === 'number' && isFinite(v) && v >= 0 ? Math.floor(v) : null }
function readCounts(text: unknown, m: number): Counts {
  let j: unknown = null
  if (typeof text === 'string') { try { j = JSON.parse(text) } catch { j = null } }
  const o = obj(j)
  if (!o) return { ...NO_COUNTS, state: 'unreadable', mtimeMs: m }
  const se = obj(o.sessions) || {}, ts = obj(o.task_sessions)
  let tasks: Record<string, string> | null = null
  if (ts) { tasks = {}; for (const [k, v] of Object.entries(ts)) if (typeof v === 'string' && WORDS.includes(v)) tasks[k] = v }
  const tst = obj(o.task_status)
  let status: Record<string, string> | null = null
  if (tst) {
    status = {}
    for (const [k, v] of Object.entries(tst)) {
      const m = k.match(TASK_KEY)
      if (m && okRef(m[1] ?? '') && okRef(m[2] ?? '') && (v === 'in-progress' || v === 'in-review')) status[k] = v
    }
  }
  const tow = obj(o.task_owner)
  let owner: Record<string, string> | null = null
  if (tow) { owner = {}; for (const [k, v] of Object.entries(tow)) if (TASK_KEY.test(k)) owner[k] = login(v) }
  return {
    state: 'ok', mtimeMs: m, in_progress: nint(o.in_progress), in_review: nint(o.in_review),
    working: nint(se.working), idle: nint(se.idle), dead: nint(se.dead), tick: nint(se.tick_working), need_you: nint(o.need_you),
    in_session: nint(se.in_session) || 0,
    in_session_agents: arr(o.in_session_agents).map(a => obj(a)).filter((a): a is Record<string, unknown> => !!a)
      .map(a => ({ type: str(a.type) || 'agent', description: str(a.description) })),
    queue: str(o.queue), tasks, status, owner, written_at: str(o.written_at),
    plugin_version: SEMVER.test(str(o.plugin_version)) ? str(o.plugin_version) : '',
    latest_version: SEMVER.test(str(o.latest_version)) ? str(o.latest_version) : '',
  }
}
// The lines of NEEDS YOU: `shown` in the AWAITING file (the block needs-you-block.sh last printed), else its `rendered`,
// whichever renderer wrote it, and only from a file no older than AWAITING.md. Anything else is empty.
const AWAITING_MD = '.loopd/AWAITING.md'
const AWAITING_JSON = '.loopd/AWAITING.json'
let rendered = ''
let renderedAt = -1
// Its `rows`' `task` paths by row id, as needRef() reads them: what a row's label shows and copies.
let needTasks: Map<string, NeedRef> = new Map()
async function refreshRendered($: any, root: string): Promise<void> {
  const mtime = async (path: string): Promise<number> => {
    let st: any = null
    try { st = await $.fs.stat(root + '/' + path) } catch { st = null }
    return st && st.kind === 'file' && typeof st.mtimeMs === 'number' ? st.mtimeMs : -1
  }
  const m = await mtime(AWAITING_JSON)
  if (m < 0 || (await mtime(AWAITING_MD)) > m) {
    if (rendered && queueLine) return
    if (rendered) reads += 1
    rendered = ''; renderedAt = -1; needTasks = new Map()
    return
  }
  if (m === renderedAt) return
  let text: unknown = null
  try { text = await $.fs.read(root + '/' + AWAITING_JSON) } catch { text = null }
  reads += 1
  renderedAt = m; rendered = ''; needTasks = new Map()
  if (!queueAsked) queueLine = ''
  try {
    const o = JSON.parse(String(text))
    if (o && typeof o.shown === 'string' && o.shown) rendered = o.shown
    else if (o && typeof o.rendered === 'string') rendered = o.rendered
    for (const r of o && Array.isArray(o.rows) ? o.rows : []) {
      const ref = r && Number.isInteger(r.id) && r.id > 0 ? needRef(raw(r.task)) : null
      if (ref) needTasks.set(String(r.id), ref)
    }
  } catch { rendered = '' }
}

// Stat every poll, read when the mtime moved, as for the snapshot. Reading never clears a
// copy line: the status line rewrites this file every few seconds.
async function refreshCounts($: any, root: string, force: boolean): Promise<void> {
  const path = root + '/' + COUNTS
  let st: any = null
  try { st = await $.fs.stat(path) } catch { st = null }
  if (!st || st.kind !== 'file') { if (counts.state !== 'absent') reads += 1; counts = NO_COUNTS; return }
  const m = typeof st.mtimeMs === 'number' ? st.mtimeMs : -2
  if (!force && counts.state !== 'absent' && m === counts.mtimeMs) return
  let text: unknown = null
  try { text = await $.fs.read(path) } catch { text = null }
  reads += 1
  counts = readCounts(text, m)
}

// ---------------------------------------------------------------- the dispatch footer
// dispatch-pass.sh's one line, AB_TICK_COST/dispatch-state in bundle-paths.sh: `gap= last= stage= rc= lock=`.
const DISPATCH = '.loopd/.tick-cost/dispatch-state'
type Dispatch = { mtimeMs: number; gap: string; gapMs: number; last: number; stage: string; lock: string; since: number }
const NO_DISPATCH: Dispatch = { mtimeMs: -1, gap: '', gapMs: NaN, last: NaN, stage: '', lock: '', since: NaN }
let dispatch: Dispatch = NO_DISPATCH
let dispatchRoot = ''
let shownFooter = ''

const isoMs = (s: string) => /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(s) ? Date.parse(s) : NaN
function readDispatch(text: unknown, m: number): Dispatch {
  const f: Record<string, string> = {}
  for (const kv of (typeof text === 'string' ? text.split('\n')[0] ?? '' : '').trim().split(/\s+/)) {
    const i = kv.indexOf('=')
    if (i > 0) f[kv.slice(0, i)] = kv.slice(i + 1)
  }
  const g = /^(\d{1,4})([mh]?)$/.exec(f.gap ?? '')
  const hours = g !== null && g[2] === 'h'
  const gapMs = g ? parseInt(g[1]!, 10) * (hours ? 3600000 : 60000) : NaN
  const [lock = '', at = ''] = (f.lock ?? '').split('@')
  return { mtimeMs: m, gap: g ? g[0] : '', gapMs,
    last: isoMs(f.last ?? ''), stage: clean(f.stage ?? ''), lock: clean(lock), since: isoMs(at) }
}
async function refreshDispatch($: any, root: string): Promise<void> {
  if (root !== dispatchRoot) { dispatch = NO_DISPATCH; dispatchRoot = root }
  if (!root) return
  let st: any = null
  try { st = await $.fs.stat(root + '/' + DISPATCH) } catch { st = null }
  const m = st && st.kind === 'file' && typeof st.mtimeMs === 'number' ? st.mtimeMs : -1
  if (m === dispatch.mtimeMs) return
  let text: unknown = null
  if (m >= 0) { try { text = await $.fs.read(root + '/' + DISPATCH) } catch { text = null } reads += 1 }
  dispatch = m < 0 ? NO_DISPATCH : readDispatch(text, typeof text === 'string' ? m : -2)
}
const hhmm = (ms: number) => { const d = new Date(ms); return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0') }
function footer(now: number): string {
  const d = dispatch
  if (!dispatchRoot) return ''
  if (d.mtimeMs === -1) return 'Dispatch: never started · ' + DISPATCH_CMD
  if (!isFinite(d.last) || !d.gap) return 'Dispatch: record unreadable · ' + DISPATCH_CMD
  const tick = MODE === 'simple' ? '' : d.lock === 'held' ? ' · tick running' + (isFinite(d.since) ? ' since ' + hhmm(d.since) : '') : d.lock === 'blocked' ? ' · tick blocked' : ''
  const overdue = now - d.last > 2 * d.gapMs
  if (d.stage === 'stopped' || overdue) return 'Dispatch: stopped — no pass since ' + hhmm(d.last) + ' (gap ' + d.gap + ') · ' + DISPATCH_CMD + tick
  return 'Dispatch: every ' + d.gap + ' · ' + (d.stage === 'started' ? 'started ' : 'last pass ') + hhmm(d.last) + ' · next ~' + hhmm(d.last + d.gapMs) + tick
}

function readMetrics(text: unknown, path: string, m: number): Metrics {
  const bad = (d: string): Metrics => ({ ...NO_METRICS, state: 'malformed', path, mtimeMs: m, detail: d })
  if (typeof text !== 'string') return bad('could not read ' + METRICS)
  let j: unknown
  try { j = JSON.parse(text) } catch { return bad(METRICS + ' is not valid JSON — the next metrics.sh run overwrites it') }
  const o = obj(j)
  if (!o) return bad(METRICS + ' is not a JSON object — the next metrics.sh run overwrites it')
  if (!METRICS_READS.includes(o.schema_version as number)) {
    return bad(METRICS + ' has schema_version ' + cut(clean(JSON.stringify(o.schema_version) ?? 'none'), 12) + '; this pane reads ' + METRICS_READS.join(' and '))
  }
  const ok = (rest: Partial<Metrics>): Metrics => ({ ...NO_METRICS, state: 'ok', path, mtimeMs: m, generated_at: str(o.generated_at), ...rest })
  const groups = readPane(o.pane)
  if (groups) return ok({ groups })
  const head = obj(o.headline) || {}
  const rows = HEADLINE.map(([key, family, label]) => {
    const f = obj(o[family])
    if (f && f.source === 'none') return { label, value: '—', stale: false }
    const v = typeof head[key] === 'string' ? clean(head[key]) : ''
    return { label, value: v || '?', stale: !!f && f.stale === true }
  })
  return ok({ groups: [{ label: '', rows }], paneNote: o.pane === undefined ? '' : 'pane block malformed — next run rewrites' })
}
function readPane(v: unknown): Metrics['groups'] | null {
  const text = (x: unknown, n: number) => typeof x === 'string' && clean(x) !== '' && cols(clean(x)) <= n ? clean(x) : null
  if (!Array.isArray(v) || v.length === 0 || v.length > PANE_GROUPS) return null
  const groups: Metrics['groups'] = []
  let total = 0
  for (const g of v) {
    const o = obj(g), label = o && text(o.label, PANE_LABEL), rows = o && o.rows
    if (!o || !label || !Array.isArray(rows) || rows.length === 0 || (total += rows.length) > PANE_ROWS) return null
    const out: Metrics['groups'][number]['rows'] = []
    for (const r of rows) {
      const x = obj(r), l = x && text(x.label, PANE_LABEL), val = x && text(x.value, PANE_VALUE)
      if (!x || !l || !val || (x.stale !== undefined && typeof x.stale !== 'boolean')) return null
      out.push({ label: l, value: val, stale: x.stale === true })
    }
    groups.push({ label, rows: out })
  }
  return groups
}
const fileCache = new Map<string, { m: number; text: string }>()
async function readMoved($: any, path: string): Promise<string> {
  let st: any = null
  try { st = await $.fs.stat(path) } catch { st = null }
  if (!st || st.kind !== 'file') { fileCache.delete(path); return '' }
  const m = typeof st.mtimeMs === 'number' ? st.mtimeMs : -2
  const had = fileCache.get(path)
  if (had && had.m === m) return had.text
  let text: unknown = null
  try { text = await $.fs.read(path) } catch { text = null }
  if (typeof text !== 'string') { fileCache.delete(path); return '' }
  fileCache.set(path, { m, text })
  return text
}
async function metricsLocked($: any, root: string): Promise<boolean> {
  let st: any = null
  try { st = await $.fs.stat(root + '/' + METRICS_LOCK) } catch { st = null }
  return !!st && typeof st.mtimeMs === 'number' && (await nowMs($)) - st.mtimeMs < LOCK_MS
}
const runFailed = (n: string | undefined) => 'last run failed (exit ' + n + '). `metrics.sh .` in the bundle root prints why.'
// Refresh in the Metrics view leaves one record per bundle, the newest press winning; no session id, no record.
async function requestMetrics($: any): Promise<void> {
  const { root } = await paneRoot($)
  const sid = await sessionId($)
  const now = await nowMs($)
  if (!root || !sid || !isFinite(now)) { note = 'metrics refresh not requested — no ' + (sid ? 'clock' : 'session id'); noteAt = now; return }
  const at = new Date(now - now % 1000).toISOString().replace('.000Z', 'Z')
  try { await $.store.set(REFRESH_KEY + root, { sessionId: sid, at }); asked = at } catch (err) { note = 'metrics refresh not requested: ' + why(err); noteAt = now }
}
// Refresh in the Projects view: one record per bundle asking refresh-state.sh for a forced carry render of the queue.
async function requestQueue($: any): Promise<void> {
  const { root } = await paneRoot($)
  const now = await nowMs($)
  if (!root) return
  if (kind !== 'ok') { queueAsked = ''; queueLine = ''; note = QUEUE_NO_BOARD; noteAt = now; return }
  if (queueOff() || !(await exists($, root + '/' + AWAITING_MD))) { queueAsked = ''; queueLine = ''; note = QUEUE_OFF; noteAt = now; return }
  const sid = await sessionId($)
  if (!sid || !isFinite(now)) { note = 'queue refresh not requested — no ' + (sid ? 'clock' : 'session id'); noteAt = now; return }
  const at = new Date(now - now % 1000).toISOString().replace('.000Z', 'Z')
  try { await $.store.set(QUEUE_KEY + root, { sessionId: sid, at }); queueAsked = at; queueLine = QUEUE_ASKED } catch (err) { note = 'queue refresh not requested: ' + why(err); noteAt = now }
}
// The newest marker at or after this pane's press settles it (another pane's later press supersedes it): served
// clears the line; failed draws its reason, `tick` the refusal, until a newer AWAITING.json is read.
async function queueState($: any, root: string): Promise<void> {
  if (!queueAsked) return
  const before = queueLine
  const ISO = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/
  const served = (await readMoved($, root + '/' + QUEUE_SERVED)).trim()
  const failed = /^(\S+) (.+)$/.exec((await readMoved($, root + '/' + QUEUE_FAILED)).trim())
  const s = ISO.test(served) && served >= queueAsked ? served : ''
  const f = failed && ISO.test(failed[1] ?? '') && (failed[1] ?? '') >= queueAsked ? failed : null
  if (f && (!s || (f[1] ?? '') > s)) { queueAsked = ''; queueLine = f[2] === 'tick' ? QUEUE_TICK : 'refresh failed: ' + clean(f[2]) }
  else if (s) { queueAsked = ''; queueLine = '' }
  if (queueLine !== before) reads += 1
}
// The pending request: '' when none or a file at least as new is read, REQUESTED until the
// hook's served marker holds it, then a failed run's exit code, or 'computing'.
async function requestState($: any, root: string, generated: string): Promise<string> {
  if (!asked || (generated !== '' && generated >= asked)) { asked = ''; return '' }
  if ((await readMoved($, root + '/' + METRICS_SERVED)).trim() !== asked) return REQUESTED
  const failed = /^exit (\d{1,3}) request (\S+)/.exec(await readMoved($, root + '/' + METRICS_FAILED))
  return failed && failed[2] === asked ? failed[1] ?? 'computing' : 'computing'
}
// The board switch, twin of scripts/lib/board-switch.sh: SNAPSHOT.json present, and no leftover
// `"board": false` (matched as text, so a config that does not parse still says off).
async function boardSwitch($: any, root: string): Promise<'on' | 'no-snapshot' | 'key-false'> {
  if (/"board"\s{0,}:\s{0,}false/.test(await readMoved($, root + '/' + CONFIG))) return 'key-false'
  return (await exists($, root + '/' + SNAPSHOT)) ? 'on' : 'no-snapshot'
}
function metricsOff(sw: 'no-snapshot' | 'key-false'): string {
  if (sw === 'no-snapshot') return 'metrics OFF — no ' + SNAPSHOT + '. The board switch turns them on: `touch ' + SNAPSHOT + '` in the bundle root.'
  return 'metrics OFF — `board` is false in ' + CONFIG + '. To turn them on, remove the key and `touch ' + SNAPSHOT + '`; /loopd:update deletes the file while the key is there.'
}
async function absentMetrics($: any, root: string): Promise<string> {
  const computing = 'computing… — this view redraws when ' + METRICS + ' lands.'
  if (await metricsLocked($, root)) return computing
  const request = await requestState($, root, '')
  if (request === REQUESTED) return REQUESTED
  if (request === 'computing') return computing
  const failed = /^exit (\d{1,3}) /.exec(await readMoved($, root + '/' + METRICS_FAILED))
  if (failed) return 'metrics not computed — ' + runFailed(failed[1])
  return 'metrics not computed yet — the next session turn computes them.'
}
async function refreshMetrics($: any, root: string, force: boolean): Promise<void> {
  const sw = await boardSwitch($, root)
  if (sw !== 'on') {
    if (metrics.state !== 'absent') reads += 1
    metrics = { ...NO_METRICS, state: 'absent', detail: metricsOff(sw) }
    return
  }
  const path = root + '/' + METRICS
  let st: any = null
  try { st = await $.fs.stat(path) } catch { st = null }
  if (!st || st.kind !== 'file') {
    if (metrics.state !== 'absent') reads += 1
    metrics = { ...NO_METRICS, state: 'absent', detail: await absentMetrics($, root) }
    return
  }
  const m = typeof st.mtimeMs === 'number' ? st.mtimeMs : -2
  const locked = await metricsLocked($, root)
  if (force || !(metrics.state === 'ok' || metrics.state === 'malformed') || path !== metrics.path || m !== metrics.mtimeMs) {
    let text: unknown = null
    try { text = await $.fs.read(path) } catch { text = null }
    reads += 1
    metrics = readMetrics(text, path, m)
  }
  const r = await requestState($, root, metrics.generated_at)
  metrics = { ...metrics, computing: locked || r === 'computing', request: r === REQUESTED ? r : /^\d+$/.test(r) ? 'refresh not computed — ' + runFailed(r) : '' }
}

// org from the tracked config, the version /loopd:init stamped; either unreadable is ''.
async function readBrand($: any, root: string): Promise<void> {
  let org = '', version = ''
  try { const o = obj(JSON.parse(await $.fs.read(root + '/' + CONFIG))); org = o ? str(o.org) : '' } catch { org = '' }
  try { const v = String(await $.fs.read(root + '/' + STAMPED)).trim(); version = SEMVER.test(v) ? v : '' } catch { version = '' }
  brand = { version, org }
  brandAt = root
}

// ---------------------------------------------------------------- the read
// The session's start directory first: a Bash `cd` moves `$.session.cwd()` but never
// `$.session.root()`, and a pane that followed the cwd lost its bundle (2026-11-11).
async function paneRoot($: any): Promise<{ root: string; cwd: string | null }> {
  let start: unknown = null
  try { start = await $.session.root() } catch { start = null }
  if (typeof start === 'string' && start.startsWith('/')) {
    const r = start.replace(/\/+$/, '')
    if (await exists($, r + '/' + CONFIG)) return { root: r, cwd: r }
  }
  let cwd: unknown = null
  try { cwd = await $.session.cwd() } catch { cwd = null }
  if (typeof cwd !== 'string' || !cwd) return { root: '', cwd: null }
  const c = cwd.replace(/\/+$/, '')
  return { root: await exists($, c + '/' + CONFIG) ? c : '', cwd: c }
}

// `force` re-reads regardless of mtime (Refresh, the first open); the poll passes false and
// reads only when stat says the file moved. Every `$` call is caught: a missing or renamed
// field, a vanished file or a refused call costs one line in the pane, never a throw.
async function refresh($: any, force: boolean): Promise<void> {
  const at = await paneRoot($)
  await refreshDispatch($, at.root)
  if (at.cwd === null) { kind = 'malformed'; board = null; detail = 'cannot read the working directory'; metrics = NO_METRICS; return }
  if (!at.root) { kind = 'not-bundle'; board = null; detail = 'not a loopd bundle — no ' + CONFIG + ' in ' + clean(at.cwd); mtimeMs = -1; metrics = NO_METRICS; return }
  const root = at.root
  await refreshCounts($, root, force)
  await queueState($, root)
  await refreshRendered($, root)
  if (view === 'metrics' && brandAt !== root) await readBrand($, root)
  if (view === 'metrics') await refreshMetrics($, root, force)
  const path = root + '/' + SNAPSHOT
  let st: any = null
  try { st = await $.fs.stat(path) } catch { st = null }
  if (!st || st.kind !== 'file') {
    kind = 'off'; board = null; mtimeMs = -1
    detail = 'board OFF — no ' + SNAPSHOT + ' here. `touch ' + SNAPSHOT + '` in the bundle root turns it on (absence is the off switch).'
    return
  }
  const m = typeof st.mtimeMs === 'number' ? st.mtimeMs : -2
  if (!force && kind !== 'unread' && m === mtimeMs) return
  let text: unknown = null
  try { text = await $.fs.read(path) } catch { text = null }
  reads += 1
  note = ''
  mtimeMs = m
  if (typeof text !== 'string') { kind = 'malformed'; board = null; detail = 'could not read ' + SNAPSHOT; return }
  let json: unknown
  try { json = JSON.parse(text) } catch { kind = 'malformed'; board = null; detail = SNAPSHOT + ' is not valid JSON — the next write-snapshot.sh run overwrites it'; return }
  const b = shape(json)
  if (!b) { kind = 'malformed'; board = null; detail = SNAPSHOT + ' is not a JSON object — the next write-snapshot.sh run overwrites it'; return }
  if (force || kind !== 'ok') await readBrand($, root)
  kind = 'ok'; board = b; detail = ''
}

function cols(s: string): number { return Array.from(s).length }
// LOGO_ROWS drawn cell by cell, one path per colour; null when a cell has no shape, so the glyph rows draw.
function markSvg(): string | null {
  const d = ['', '']
  let w = 0
  for (const [y, r] of LOGO_ROWS.entries()) {
    let x = 0
    for (const [i, span] of r.split('|').entries()) for (const g of span) {
      if (g !== ' ') { if (!i || i > 2 || !MARK_CELLS[g]) return null; d[i - 1] += `M${2 * x} ${4 * y}${MARK_CELLS[g]}` }
      x++
    }
    w = Math.max(w, x)
  }
  const [vw, vh] = [2 * w, 4 * LOGO_ROWS.length]
  const [pw, ph] = [10 * vw, 10 * vh]
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${vw} ${vh}" width="${pw}" height="${ph}">` +
    [GATE, TUBE].map((look, i) => `<path fill="${look.color}" d="${d[i]}"/>`).join('') + '</svg>'
}
// Cut by code point, so a surrogate pair is never split.
function cut(s: string, n: number): string {
  const cp = Array.from(s)
  return cp.length <= n ? s : cp.slice(0, Math.max(0, n - 1)).join('') + '…'
}
// `first` is the first line's room, narrower where a right-aligned cell shares that line.
function wrap(s: string, n: number, max: number, first = n): string[] {
  const out: string[] = []
  const lim = () => out.length ? n : first
  let cur = ''
  const words = s.split(' ')
  for (let i = 0; i < words.length; i++) {
    let w = words[i] ?? ''
    while (cols(w) > lim()) {
      const room = cur ? lim() - cols(cur) - 1 : lim()
      if (room < 1) { out.push(cur); cur = ''; continue }
      const cp = Array.from(w)
      out.push((cur ? cur + ' ' : '') + cp.slice(0, room).join(''))
      cur = ''; w = cp.slice(room).join('')
    }
    if (!cur) cur = w
    else if (cols(cur) + 1 + cols(w) <= lim()) cur += ' ' + w
    else { out.push(cur); cur = w }
    if (out.length >= max) {
      return [...out.slice(0, max - 1), cut([...out.slice(max - 1), cur, ...words.slice(i + 1)].filter(Boolean).join(' '), max > 1 ? n : first)]
    }
  }
  if (cur || !out.length) out.push(cur)
  return out
}
// ---------------------------------------------------------------- NEEDS YOU, drawn in needs-you-rows.py's grammar
const WIDE_CP: [number, number][] = [[0x1100, 0x115f], [0x2e80, 0x303e], [0x3041, 0x33ff], [0x3400, 0x4dbf], [0x4e00, 0x9fff],
  [0xa000, 0xa4cf], [0xac00, 0xd7a3], [0xf900, 0xfaff], [0xfe30, 0xfe4f], [0xff00, 0xff60], [0xffe0, 0xffe6], [0x20000, 0x3fffd]]
let EMOJI_P: RegExp | null = null
try { EMOJI_P = new RegExp('^\\p{Emoji_Presentation}$', 'u') } catch { EMOJI_P = null }
function cells(s: string): string[] {
  const out: string[] = []
  for (const c of s) { if (c === '\ufe0f' && out.length) out[out.length - 1] += c; else out.push(c) }
  return out
}
function cellW(c: string): number {
  if (c.length > 1 && c.endsWith('\ufe0f')) return 2
  const n = c.codePointAt(0) ?? 0
  return (EMOJI_P && EMOJI_P.test(c)) || WIDE_CP.some(([a, b]) => n >= a && n <= b) ? 2 : 1
}
function dw(s: string): number { return cells(s).reduce((n, c) => n + cellW(c), 0) }
function dpad(s: string, n: number): string { return s + ' '.repeat(Math.max(0, n - dw(s))) }
function dcut(s: string, n: number): string {
  if (dw(s) <= n) return s
  let out = ''
  let used = 0
  for (const c of cells(s)) { if (used + cellW(c) > n - 1) break; out += c; used += cellW(c) }
  return out.replace(/[ ·,:;—]+$/u, '') + '…'
}
function dwrap(s: string, n: number): string[] {
  const indent = /^ */.exec(s)![0]
  const room = Math.max(2, n - indent.length)
  const out: string[] = []
  let cur = ''
  for (let w of s.slice(indent.length).split(' ')) {
    while (dw(w) > room) {
      if (cur && room - dw(cur) - 1 < 2) { out.push(cur); cur = '' }
      const r = cur ? room - dw(cur) - 1 : room
      let head = ''
      let used = 0
      for (const c of cells(w)) { if (used + cellW(c) > r) break; head += c; used += cellW(c) }
      out.push(cur ? cur + ' ' + head : head); cur = ''; w = w.slice(head.length)
    }
    if (!cur) cur = w
    else if (dw(cur) + 1 + dw(w) <= room) cur += ' ' + w
    else { out.push(cur); cur = w }
  }
  out.push(cur)
  return out.map(l => indent + l)
}
const MD_UNIT = /`([^`]*)`|\[((?:\\.|[^\]\\])*)\]\([^)\s]*\)|\\(.)|\*\*|`/gu
function plain(s: string): string {
  return s.replace(MD_UNIT, (_m: string, code?: string, label?: string, esc?: string) =>
    code !== undefined ? code : label !== undefined ? plain(label) : esc !== undefined ? esc : '')
}
const NEED_HEADING = /^ℹ️ \*\*Needs you:\*\*$/
const NEED_ROW = /^- #(\d+) (\S+) \*\*([a-z]+)\*\* — (?:\[((?:\\.|[^\]\\])*)\]\([^)\s]*\)|(.+?))(?: · (.*?))?(?: `((?:prom|mrg|cls|ans|ok|go) \1)`)?$/u
const NEED_ALL = /^All items at once, with the recommendations: `((?:prom|mrg|ok|ans)(?: \d+(?:-\d+)?)+(?:; (?:prom|mrg|ok|ans)(?: \d+(?:-\d+)?)+)*)`$/
const NEED_URL = /https?:\/\/[^\s<>\x22]*[^\s<>\x22.,;:!?)\]]/g
const NEED_DONE = /^(.*?)(?: · )?(then answer Q\d+ `done`)$/u
const NEED_WARN = /^(.*?)(?: · )?(⚠ \d+ warnings?)$/u
const NEED_COMMAND = /^`[^`]+`$/
const NEED_OPTIONAL = /^Optional \((\d+)\):$/
const NEED_FOLD = 3
const NEED_TITLE_MIN = 8
const NEED_DETAIL = 3
// A question row's detail is never cut: its options are what the owner answers with.
const NEED_QUESTION = /^(?:answer|grant)$/
// The label column is the widest label, each cut at NEED_LABEL_MAX, or sooner where the title would fall under
// NEED_TITLE_MIN, a task label's `/t<nnn>` never; detail lines indent at most NEED_INSET. Its copy stays whole.
const NEED_ID_MAX = 6
const NEED_INSET = 4
const NEED_LABEL_MAX = 16
// A row's document, bundle-relative as `rows[].task` gives it: a task labels `<slug>/t<nnn>` and copies `<slug>/<task file stem>`;
// a project labels and copies its slug. Any other path, and a row with none, keeps `#<id>` and copies nothing.
const NEED_TASK = /^\/?projects\/([^/]+)\/(?:tasks\/(task-(\d+)(?:-[^/]*)?)\.md|project\.md)$/
type NeedRef = { label: string, ref: string }
function needRef(task: string): NeedRef | null {
  const m = NEED_TASK.exec(task)
  if (!m || !okRef(m[1] ?? '') || (m[2] !== undefined && !okRef(m[2]))) return null
  return m[2] !== undefined ? { label: m[1] + '/t' + m[3], ref: m[1] + '/' + m[2] } : { label: m[1]!, ref: m[1]! }
}
type NeedRow = { n: string, id: string, glyph: string, verb: string, title: string, linked: boolean, ask: string, warn: string, rec: string, reply: string, copy: string }
type NeedLine = { kind: 'row', row: NeedRow, optional: boolean } | { kind: 'command' | 'plain', text: string, copy: string, optional: boolean }
  | { kind: 'optional', n: string }
function needRow(l: string): NeedRow | null {
  const m = NEED_ROW.exec(l)
  if (!m) return null
  let trailer = m[6] ?? ''
  let reply = m[7] ?? ''
  const done = reply ? null : NEED_DONE.exec(trailer)
  if (done) { trailer = done[1] ?? ''; reply = done[2] ?? '' }
  const at = (' · ' + trailer).lastIndexOf(' · Recommend: ')
  const rec = at < 0 ? '' : (' · ' + trailer).slice(at + 3)
  let ask = at < 0 ? trailer : (' · ' + trailer).slice(3, Math.max(3, at))
  const warn = NEED_WARN.exec(ask)
  if (warn) ask = warn[1] ?? ''
  return { n: m[1] ?? '', id: '#' + m[1], glyph: m[2] ?? '', verb: m[3] ?? '', title: plain(m[4] ?? m[5] ?? ''), linked: m[4] !== undefined, ask: plain(ask), warn: warn ? warn[2] ?? '' : '', rec: plain(rec), reply: plain(reply), copy: m[7] ?? '' }
}
function needLines(block: string): NeedLine[] {
  const out: NeedLine[] = []
  let optional = false
  let prev: NeedLine | null = null
  for (const [i, raw] of block.replace(/\n$/, '').split('\n').entries()) {
    if (i === 0 && NEED_HEADING.test(raw)) continue
    const l = raw.replace(CAT_C, '')
    const o = NEED_OPTIONAL.exec(l)
    const row = o ? null : needRow(l)
    const next: NeedLine = o ? { kind: 'optional', n: o[1] ?? '' }
      : row ? { kind: 'row', row, optional }
      : prev && prev.kind === 'row' && !optional && NEED_COMMAND.test(l) ? { kind: 'command', text: plain(l), copy: '', optional }
      : { kind: 'plain', text: plain(l), copy: NEED_ALL.exec(l)?.[1] ?? '', optional }
    if (o) optional = true
    out.push(next)
    prev = next
  }
  return out
}
// A segment's third field is what a press on it copies: only a row's label, its reply token and the all-at-once span have one.
type NeedSeg = [string, 'id' | 'verb' | 'title' | 'text' | 'token' | 'muted', string?]
type NeedDrawn = { segs: NeedSeg[] }
function needDraw(block: string, W: number, refs: Map<string, NeedRef> = new Map()): NeedDrawn[] {
  const parsed = needLines(block)
  const rows = parsed.flatMap(p => p.kind === 'row' ? [p.row] : [])
  const verbW = Math.max(0, ...rows.map(r => dw(r.verb)))
  const glyphW = Math.max(0, ...rows.map(r => dw(r.glyph)))
  const labelW = Math.max(NEED_ID_MAX, Math.min(NEED_LABEL_MAX, W - glyphW - verbW - 3 - NEED_TITLE_MIN))
  const label = (r: NeedRow) => {
    const l = refs.get(r.n)?.label ?? r.id
    const at = l.lastIndexOf('/')
    return at < 0 || dw(l) <= labelW ? dcut(l, labelW) : dcut(l.slice(0, at), labelW - dw(l.slice(at))) + l.slice(at)
  }
  const idW = Math.max(0, ...rows.map(r => dw(label(r))))
  const lead = (r: NeedRow): NeedSeg[] => [[label(r), 'id', refs.get(r.n)?.ref ?? ''], [' '.repeat(Math.max(0, idW - dw(label(r))) + 1), 'id'],
    [dpad(r.glyph, glyphW) + ' ' + dpad(r.verb, verbW) + ' ', 'verb']]
  const leadOf = (r: NeedRow) => Math.max(idW, dw(label(r))) + glyphW + verbW + 3
  const inset = ' '.repeat(Math.min(idW + 1, NEED_INSET, Math.max(0, W - 20)))
  const n = Math.max(2, W - inset.length)
  const detail = (r: NeedRow): string[] => {
    const tail = [r.warn, r.rec].filter(Boolean).join(' · ')
    const token = r.reply.replace(/ /g, '\u00a0')
    const lay = (ask: string, tail: string) => [ask, tail].filter(Boolean).join(' · ') + (token ? (ask || tail ? ' ' : '') + token : '')
    // c cut at its end to the most cells, at least lo, that keep pre, c and s within NEED_DETAIL lines.
    const fit = (pre: string, c: string, s: string, lo = 2): string[] | null => {
      const wrap = (m: number) => dwrap([pre, dcut(c, m), s].filter(Boolean).join(' '), n)
      let best: string[] | null = null
      for (let hi = dw(c) - 1; lo <= hi;) {
        const m = (lo + hi) >> 1
        const got = wrap(m)
        if (got.length <= NEED_DETAIL) { best = got; lo = m + 1 } else hi = m - 1
      }
      return best
    }
    const most = NEED_QUESTION.test(r.verb) ? Infinity : NEED_DETAIL
    const why = r.rec.indexOf(' — ')
    const kept = [r.warn, r.rec.slice(0, why)].filter(Boolean).join(' · ')
    let lines = lay(r.ask, tail) ? dwrap(lay(r.ask, tail), n) : []
    if (lines.length > most && why >= 0) lines = fit(r.ask && r.ask + ' ·', tail, token, dw(kept) + 2) ?? lines
    if (lines.length > most && r.ask) lines = fit('', r.ask, tail ? '· ' + lay('', tail) : token) ?? dwrap(lay('', tail), n)
    if (lines.length > most && why >= 0) lines = fit('', tail, token, dw(kept) + 2) ?? lines
    const last = lines.length - 1
    if (token && last >= 0 && lines[last]!.endsWith(token)) {
      const text = lines[last]!.slice(0, -token.length).trimEnd()
      lines[last] = text + (!text ? '' : dw(text) + 2 + dw(token) <= n ? '  ' : ' ') + token
    }
    return lines.map(l => l.replace(/\u00a0/g, ' '))
  }
  const spill = (r: NeedRow): NeedRow => {
    const words = r.title.split(' ')
    const room = W - leadOf(r)
    let i = 1
    for (let used = dw(words[0]!); i < words.length && used + 1 + dw(words[i]!) <= room; i++) used += 1 + dw(words[i]!)
    return r.linked || i === words.length ? r : { ...r, title: words.slice(0, i).join(' '), ask: [words.slice(i).join(' '), r.ask].filter(Boolean).join(' · ') }
  }
  const out: NeedDrawn[] = []
  const put = (...segs: NeedSeg[]) => out.push({ segs })
  const optional = parsed.filter(p => p.kind === 'row' && p.optional).length
  const urls = (r: NeedRow) => ((r.title + ' ' + r.ask).match(NEED_URL) ?? []).filter(u => !u.endsWith('…'))
  const putUrl = (url: string, look: 'text' | 'muted') => {
    const at = dw(url) <= n ? inset : ''
    for (const l of dwrap(url, W - at.length)) put([at + l, look])
  }
  let shown = 0
  let folding = false
  for (const p of parsed) {
    if (p.kind === 'row' && p.optional && ++shown > NEED_FOLD) {
      if (shown === NEED_FOLD + 1) put(['+' + (optional - NEED_FOLD) + ' more · /loopd:whats-up', 'muted'])
      folding = true
      continue
    }
    if (folding && p.kind === 'plain' && /^\s/.test(p.text)) continue
    folding = false
    if (p.kind === 'optional') {
      if (out.length && optional) put([' ', 'text'])
      put(['OPTIONAL (' + p.n + ')', 'muted'])
      continue
    }
    if (p.kind === 'row' && p.optional) {
      const room = (keep: string) => W - leadOf(p.row) - (keep ? dw(keep) + 3 : 0)
      let keep = [p.row.warn, p.row.rec && p.row.rec.split(' — ')[0]].filter(Boolean).join(' · ')
      if (room(keep) < Math.min(NEED_TITLE_MIN, dw(p.row.title))) keep = p.row.warn
      const title = dcut(p.row.title, Math.max(NEED_TITLE_MIN, room(keep)))
      put(...lead(p.row), [title, 'title'], [keep ? ' · ' + keep : '', 'muted'])
      for (const url of urls(p.row)) if (!title.includes(url)) putUrl(url, 'muted')
    } else if (p.kind === 'row') {
      const lay = (row: NeedRow) => {
        const r = spill(row)
        return { r, title: dcut(r.title, Math.max(1, W - leadOf(r))), lines: detail(r) }
      }
      let drawn = lay(p.row)
      const lost = p.row.linked ? [] : urls(p.row).filter(u => ![drawn.title, ...drawn.lines].some(l => l.includes(u)))
      if (lost.length) {
        const without = (s: string) => s.split(' ').filter(w => !lost.some(u => w.includes(u))).join(' ')
        drawn = lay({ ...p.row, title: without(p.row.title), ask: without(p.row.ask) })
      }
      const { r, title, lines } = drawn
      put(...lead(r), [title, 'title'])
      for (const url of lost) putUrl(url, 'text')
      for (const l of lines) {
        const at = r.reply ? l.lastIndexOf(r.reply) : -1
        if (at >= 0 && at + r.reply.length === l.length) put([inset + l.slice(0, at), 'text'], [r.reply, 'token', r.copy])
        else put([inset + l, 'text'])
      }
    } else if (p.kind === 'command') {
      const at = p.text.split(' ').every(w => dw(w) <= n) ? inset : ''
      for (const l of dwrap(p.text, W - at.length)) put([at + l, 'token'])
    } else if (p.copy) {
      // The all-at-once line: one blank line above it, its span drawn and pressed as a token, the words before it plain.
      if (out.length && out[out.length - 1]!.segs.some(([s]) => s.trim())) put([' ', 'text'])
      let before = p.text.slice(0, p.text.length - p.copy.length).replace(/ /g, '').length
      for (const l of dw(p.text) <= W ? [p.text] : dwrap(p.text, W)) {
        let at = 0
        while (at < l.length && before > 0) { if (l[at] !== ' ') before -= 1; at += 1 }
        while (at < l.length && l[at] === ' ') at += 1
        put([l.slice(0, at), 'text'], [l.slice(at), 'token', p.copy])
      }
    } else for (const l of p.text && dw(p.text) <= W ? [p.text] : dwrap(p.text || ' ', W)) put([l, p.optional ? 'muted' : 'text'])
  }
  return out
}
function age(now: number, at: string): string {
  const s = (now - (/^\d{4}-\d\d-\d\dT/.test(at) ? Date.parse(at) : NaN)) / 1000
  if (!isFinite(s) || s < 0) return 'age unknown'
  if (s < 60) return 'just now'
  if (s < 3600) return Math.floor(s / 60) + ' min ago'
  if (s < 48 * 3600) return Math.floor(s / 3600) + ' h ago'
  return Math.floor(s / 86400) + ' d ago'
}
async function nowMs($: any): Promise<number> {
  try { const n = await $.clock.now(); return typeof n === 'number' ? n : NaN } catch { return NaN }
}

// counts.json's numbers as drawn: `?` for one the file does not give.
const nstr = (v: N) => v === null ? '?' : String(v)
// The bar prints no need-you segment with the queue off, a choice the human made; so neither does the pane.
const queueOff = () => counts.state === 'ok' && counts.queue === 'off'
// The header age: written_at in counts.json, rewritten on every bar redraw, over
// generated_at in the snapshot, which an idle tick leaves hours old.
function headAge(now: number, b: Board): string {
  const w = counts.written_at
  return age(now, counts.state === 'ok' && /^\d{4}-\d\d-\d\dT/.test(w) && isFinite(Date.parse(w)) ? w : b.generated_at)
}
// NEEDS YOU's own age: the newer of a tick's render of AWAITING.md and an out-of-tick render's `Updated:`.
const needAge = (now: number, b: Board) => {
  const at = b.updated && (b.refreshed === 'never' || !b.refreshed || b.updated > b.refreshed) ? b.updated : b.refreshed
  return at === 'never' ? 'never' : at ? age(now, at) : ''
}
// A NaN on either side keeps the note: a clock that cannot be read never hides it.
const noteLive = (now: number) => note !== '' && !(now - noteAt >= NOTE_MS)
const countsGone = () => counts.state !== 'ok'
function newer(a: string, b: string): boolean {
  const x = a.split('.').map(Number), y = b.split('.').map(Number)
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return (x[i] ?? NaN) > (y[i] ?? NaN)
  return false
}
const updateDue = () => counts.state === 'ok' && !!counts.plugin_version && !!counts.latest_version && newer(counts.latest_version, counts.plugin_version)
// What the poll compares: an age or a note's expiry changing redraws.
const metricsAge = (now: number) => metrics.state !== 'ok' ? metrics.detail : (metrics.computing ? 'computing…' : age(now, metrics.generated_at)) + metrics.request
function ageKey(now: number): string { return (view === 'metrics' ? metricsAge(now) : board ? headAge(now, board) + '|' + needAge(now, board) : '') + '|' + noteLive(now) }

function summary(): string {
  if (kind !== 'ok' || !board) return detail
  return 'loopd board: ' + board.projects + ' project(s) · ' + board.tasks + ' task(s)' + (queueOff() ? '' : ' · ' + nstr(counts.need_you) + ' awaiting you')
}

// ---------------------------------------------------------------- the copy
// A ref is a slug or a task file stem in the shape a folder name takes: a total match, so
// no path separator, `..`, whitespace or control character can ride along into a paste.
function okRef(s: string): boolean { return SAFE.test(s) && !s.includes('..') }
// isCopied true is what the API says, OSC 52 included; a result of no known shape is not
// a confirmation, so it reads `copy sent`.
async function copyRef($: any, ref: string, surface: unknown): Promise<void> {
  if (!ref) note = 'copy refused: bad ref'
  else {
    let r: any = null
    try { r = await $.ui.copy(surface ? { text: ref, surface } : { text: ref }) } catch (err) { r = { isCopied: false, reason: why(err) } }
    note = r && r.isCopied === true ? 'copied: ' + ref
      : r && r.isCopied === false ? 'copy failed: ' + (clean(r.reason) || 'refused')
      : 'copy sent ' + ref
  }
  noteAt = await nowMs($)
  try { $.ui.invalidate('ui.render') } catch { /* no surface to redraw */ }
}

// ---------------------------------------------------------------- the drawing
// Function-call form (this is a .ts file, so no JSX); Box, Text and Button are the
// elements every surface draws. Every string passed to Text has been through clean().
function draw($: any, e: any, now: number): any {
  const { Box, Text, Button, Svg } = $.ui.resolve(e)
  const line = (s: string, props: Record<string, unknown> = {}) => Text({ mono: true, ...props, children: [s] })
  const seg = (s: string, props: Record<string, unknown> = {}) => s ? Text({ mono: true, ...props, children: [s] }) : null
  const row = (...parts: any[]) => Text({ mono: true, children: parts.filter(Boolean) })
  // A row with one pressable part: Button is the kit's only pressable, and it cannot sit inside a Text.
  const pressRow = (...parts: any[]) => Box({ flexDirection: 'row', children: parts.filter(Boolean) })
  // https://code.claude.com/docs/en/plugins/mods/reference#buttons-with-children-in-the-desktop-app-and-vs-code
  const copyBox = (key: string, width: number, label: any, ref: string) => Box({ width, overflow: 'hidden', children: [
    Button({ key, plain: true, children: [label], onPress: (press: any) => copyRef($, ref, press && press.surface) })] })
  const copyButton = (key: string, s: string, look: Record<string, unknown>, ref: string) => copyBox(key, cols(s), line(s, look), ref)
  const rows: any[] = []
  const W = (toint(e && e.props ? e.props.bodyColumns : 0) || WIDTH) - 2 * PAD
  const fit = (s: string, room: number) => cut(s, Math.max(1, room))
  shownAge = ageKey(now)
  const gap = (used: number) => ' '.repeat(Math.max(1, W - used))
  // The banner's mark, the brand line beside row 2 and a rule beside row 3 to the edge;
  // the age right-aligned on its own line under it.
  const banner = (group: string, at: string) => {
    const marks = LOGO_ROWS.map(r => r.split('|'))
    const lw = Math.max(...marks.map(m => cols(m.join(''))))
    const v = counts.plugin_version || brand.version, room = W - lw - 1
    const named = 'loopd' + (v ? ' v' + v : '')
    // Group and org are what the width takes; they go whole when under two of their characters would show.
    const brandLine = room - cols(named) < 5 ? named : [named, group, brand.org ? 'org: ' + brand.org : ''].filter(Boolean).join(' · ')
    const ageRow = at ? [row(seg(gap(cols(at))), seg(at, MUTED))] : []
    const source = e && e.surface === 'desktop' && typeof Svg === 'function' ? markSvg() : null
    const mark = source ? Svg({ source, alt: 'loopd' }) : null
    if (mark && mark.type === 'Svg') return [Box({ flexDirection: 'row', children: [
      Box({ width: lw + 1, paddingRight: 1, children: [mark] }),
      Box({ flexDirection: 'column', width: Math.max(1, room), children: [line(' '), line(fit(brandLine, room), { ...TEXT, bold: true }), line('─'.repeat(Math.max(1, room)), LINE)] }),
    ] }), ...ageRow]
    return [...marks.map(([indent = '', pink = '', blue = ''], i) => {
      const pad = seg(' '.repeat(lw - cols(indent + pink + blue) + 1))
      return row(seg(indent), seg(pink, GATE), seg(blue, TUBE),
        ...(i === 1 ? [pad, seg(fit(brandLine, room), { ...TEXT, bold: true })] : i === 2 ? [pad, seg('─'.repeat(Math.max(1, room)), LINE)] : []))
    }), ...ageRow]
  }

  const pick = (v: typeof view) => async () => {
    if (view === v) return
    view = v
    try { await reread($, false) } catch { /* the next poll reads again */ }
    try { $.ui.invalidate('ui.render') } catch { /* no surface to redraw */ }
  }
  const tab = (v: typeof view, s: string) => [seg(view === v ? '▸ ' : '  ', HEAD),
    Button({ key: 'view-' + v, label: s, plain: true, children: [Text({ mono: true, ...(view === v ? { ...HEAD, bold: true } : MUTED), children: [s] })], onPress: pick(v) })]
  rows.push(Box({ key: 'views', flexDirection: 'column', children: [
    Box({ flexDirection: 'row', children: [...tab('projects', 'Projects'), seg('  '), ...tab('metrics', 'Metrics')].filter(Boolean) }),
    line(' '),
  ] }))

  let footRoom = true
  if (view === 'metrics') {
    const body = toint(e && e.props && e.props.scroll ? e.props.scroll.bodyRows : 0)
    const showBanner = body <= 0 || body >= BANNER_MIN_ROWS
    const group = board ? board.group : ''
    if (metrics.state !== 'ok') {
      if (showBanner) rows.push(...banner(group, ''), line(' '))
      rows.push(metrics.state === 'unread' ? line(kind === 'not-bundle' || kind === 'malformed' ? detail : 'loopd metrics: reading…', { dimColor: kind === 'unread' }) : line(metrics.detail))
    } else {
      const top = [...(showBanner ? banner(group, metrics.computing ? 'computing…' : age(now, metrics.generated_at)) : []),
        ...[metrics.request, metrics.paneNote].flatMap(s => s ? wrap(s, W, ROW_LINES) : []).map(l => line(l, MUTED))]
      const head = [...top, ...(top.length ? [line(' ')] : []), row(seg('METRICS', { ...HEAD, bold: true })), line(' ')]
      rows.push(...head)
      const blocks: { lines: any[]; figure: boolean }[] = []
      for (const g of metrics.groups) {
        if (g.label) blocks.push({ lines: [line(g.label, HEAD)], figure: false })
        g.rows.forEach(({ label, value, stale }, i) => {
          const v = stale ? value + ' · stale' : value
          const look = value === '—' || value === '?' ? MUTED : i % 2 ? TEXT : ON_SHADE
          const lines = cols(label) + 2 + cols(v) <= W ? [row(seg(label, MUTED), seg(gap(cols(label) + cols(v))), seg(v, look))]
            : [line(label, MUTED), ...wrap(v, Math.max(1, W - 3), Infinity).map(l => row(seg('   '), seg(l, look)))]
          blocks.push({ figure: true, lines: i % 2 ? lines : lines.map(l => Box({ ...SHADE, children: [l] })) })
        })
      }
      const room = body > 0 ? body - VIEW_LINES - head.length - BUTTON_LINES : Infinity
      footRoom = room >= 0
      let shown = blocks
      if (blocks.reduce((n, b) => n + b.lines.length, 0) > room) {
        shown = []
        let used = 0
        for (const b of blocks) { if (used + b.lines.length > room - 1) break; shown.push(b); used += b.lines.length }
        while (shown.length && !shown[shown.length - 1]!.figure) shown.pop()
      }
      for (const b of shown) rows.push(...b.lines)
      const hidden = blocks.filter(b => b.figure).length - shown.filter(b => b.figure).length
      if (hidden > 0 && room >= 1) rows.push(line('… ' + hidden + ' more', MUTED))
    }
  } else if (kind !== 'ok' || !board) {
    rows.push(line(kind === 'unread' ? 'loopd board: reading…' : detail, { dimColor: kind === 'unread' }))
  } else {
    const b = board
    const needs = (t: Task) => (VERBS as readonly string[]).includes(t.awaiting)
    const pathOf = (slug: string, task: string) => okRef(slug) && okRef(task) ? PROJECTS_DIR + '/' + slug + '/' + TASKS_DIR + '/' + task + TASK_SUFFIX : ''
    const taskPath = (p: Project, t: { ref: string }) => pathOf(p.ref, t.ref)

    // A row is placed by task_status in counts.json, the source of the heading count; the
    // snapshot, written at tick close and so possibly stale, only names the row.
    // A task of another owner (task_owner in the counts file, the rule the bar prints by; the project owner in the
    // snapshot only under a writer without it) is not listed: it counts into one dim `+N by @login` line under its section.
    type Live = { path: string; head: string; title: string; mark: string; other: boolean; owner: string }
    const live = (p: Project | undefined, t: Task | undefined, slug: string | undefined, id: string | undefined, path: string): Live => {
      const by = counts.state === 'ok' ? counts.owner : null
      const other = by ? path in by : !!p && !p.mine
      const owner = by ? by[path] || '' : other && p ? p.owner : ''
      return t
        ? { path, head: '   ' + (t.assignee || 'unassigned') + '  ', title: t.title || t.id, mark: t.prs.length && t.pr_mergeable !== 'MERGEABLE' ? '  PR ' + (t.pr_mergeable || 'UNKNOWN') : '', other, owner }
        : { path, head: '   ', title: clean(slug) + ' · ' + clean(id), mark: '', other, owner }
    }
    const progress: Live[] = []
    const review: Live[] = []
    const st = counts.state === 'ok' ? counts.status : null
    if (st) {
      for (const [path, s] of Object.entries(st)) {
        const [, slug, id] = path.match(TASK_KEY) || []
        const p = b.rows.find(r => r.ref === slug)
        ;(s === 'in-progress' ? progress : review).push(live(p, p && p.tasks.find(x => x.ref === id), slug, id, path))
      }
    } else for (const p of b.rows) for (const t of p.tasks) {
      if (t.status === 'in-progress') progress.push(live(p, t, p.ref, t.ref, taskPath(p, t)))
      else if (t.status === 'in-review') review.push(live(p, t, p.ref, t.ref, taskPath(p, t)))
    }
    const mine = (xs: Live[]) => xs.filter(x => !x.other)
    // A heading with another owner among its rows counts only those listed; else it is the number counts.json gives, as the bar.
    const own = (v: N, xs: Live[]) => v === null || xs.every(x => !x.other) ? v : mine(xs).length
    const othersLine = (xs: Live[]) => {
      const by = new Map<string, number>()
      for (const x of xs) if (x.other) by.set(x.owner, (by.get(x.owner) || 0) + 1)
      // Packed whole entries, never ROW_LINES: a clipped count is a wrong count.
      const room = Math.max(1, W - 3), out: string[] = []
      let open = false
      for (const [o, n] of by) {
        const x = '+' + n + ' by ' + (o ? '@' + o : 'another owner')
        if (open && cols(out[out.length - 1] ?? '') + 3 + cols(x) <= room) out[out.length - 1] += ' · ' + x
        else { const w = wrap(x, room, Infinity); out.push(...w); open = w.length === 1 }
      }
      for (const l of out) rows.push(line('   ' + l, MUTED))
    }
    const needYou = (n: number | string) => n + (n === 1 ? ' needs you' : ' need you')
    // `?` is drawn, never taken for a zero; PROJECTS hides a known zero, the three sections under it show it.
    const heading = (s: string, v: N, look: Record<string, unknown>, zero = false, tail = '') =>
      row(seg(s, { ...look, bold: true }), seg(v === 0 && !zero ? '' : ' (' + nstr(v) + ')', look), ...(tail ? [seg(tail, MUTED)] : []))
    const showNeed = !queueOff()

    rows.push(...banner(b.group, headAge(now, b)))
    rows.push(line(' '))

    rows.push(heading('PROJECTS', b.rows.length, HEAD))
    const ranked = b.rows.map((p, i) => {
      let n = 0
      if (queueOff()) { /* the bar draws no need-you count, so no project does */ }
      else if (b.items) { for (const it of collapse(b.items)) if (it.slug === p.ref && it.verb !== 'close') n += 1 }
      else if (!b.itemsUnknown) for (const t of p.tasks) if (needs(t)) n += 1
      // Own work, then other owners' (one dim line each), then closed whoever owns it.
      const group = p.status === 'done' ? 2 : p.mine ? 0 : 1
      return { p, n, i, group, rank: n ? 0 : p.status === 'active' ? 1 : p.status === 'paused' ? 2 : p.status === 'done' ? 3 : 4 }
    }).sort((x, y) => x.group - y.group || x.rank - y.rank || x.i - y.i)
    ranked.forEach(({ p, n, group }, k) => {
      const active = p.status === 'active'
      if (group === 1) {
        if (k === 0 || ranked[k - 1]?.group !== 1) rows.push(line(' '))
        const live = p.tasks.filter(t => t.status !== 'cancelled')
        const state = p.closable ? 'done' : p.status === 'paused' ? 'paused' : active && live.length ? live.filter(t => t.status === 'done').length + '/' + live.length : ''
        const right = [p.owner ? '@' + p.owner : '', state].filter(Boolean).join('  ')
        const title = fit(p.slug, W - 2 - (right ? cols(right) + 1 : 0))
        rows.push(pressRow(seg((p.closable ? '✓' : active ? '●' : p.status === 'paused' ? '○' : '·') + ' ', MUTED),
          copyButton('copy-project-' + k, title, MUTED, okRef(p.ref) ? p.ref : ''), right ? seg(gap(2 + cols(title) + cols(right)) + right, MUTED) : null))
        return
      }
      rows.push(line(' '))
      // closable is finished work, its close a NEEDS YOU row once closeAfterDays pass; status done is a closed, retained folder.
      const [glyph, look] = p.closable ? ['✓', DONE] : active ? ['●', WORK] : p.status === 'paused' ? ['○', MUTED] : p.status === 'done' ? ['✓', CLOSED] : ['·', MUTED]
      const tail: [string, Record<string, unknown>][] = []
      if (n) tail.push([needYou(n), NEEDS_YOU])
      // Off task_sessions, never the snapshot: the PM tick has no key there, so it never marks a project.
      const ts = counts.state === 'ok' ? counts.tasks : null
      if (group === 0 && ts && Object.entries(ts).some(([k, s]) => s === 'working' && (k.match(TASK_KEY) || [])[1] === p.ref)) tail.push(['running', DONE])
      if (p.closable) tail.push(['done', DONE])
      else if (p.status === 'paused') tail.push(['paused', MUTED])
      else if (p.status === 'done') tail.push(['closed', CLOSED])
      const tailCols = cols(tail.map(([s]) => s).join(' · '))
      const title = fit(p.slug, W - 2 - (tailCols ? tailCols + 1 : 0))
      const parts = [seg(glyph + ' ', look), copyButton('copy-project-' + k, title, active || n ? TEXT : MUTED, okRef(p.ref) ? p.ref : '')]
      if (tailCols) parts.push(seg(gap(2 + cols(title) + tailCols)), ...tail.flatMap(([s, c], j) => tints.size ? [seg(j ? ' · ' : '', c), seg(s, chip(c))] : [seg((j ? ' · ' : '') + s, c)]))
      rows.push(pressRow(...parts))
      if (!active) return
      const live = p.tasks.filter(t => t.status !== 'cancelled')
      const done = live.filter(t => t.status === 'done').length
      const sub: any[] = []
      if (live.length) {
        const fill = Math.floor(BAR * done / live.length)
        sub.push(seg('█'.repeat(fill), FILL), tints.size ? seg(' '.repeat(BAR - fill), { backgroundColor: tints.get(FILL.color) }) : seg('░'.repeat(BAR - fill), RULE), seg('  ' + done + '/' + live.length, MUTED))
      }
      if (p.phase_total) sub.push(seg((sub.length ? '  ' : '') + 'phases ' + p.phase_done + '/' + p.phase_total, MUTED))
      if (sub.length) rows.push(row(seg('  '), ...sub))
    })

    rows.push(line(' '))
    rows.push(line(' '))
    const LOOK: Record<string, Record<string, unknown>> = { working: WORK, idle: MUTED, dead: NEEDS_YOU }
    const c = counts
    rows.push(heading('IN PROGRESS', own(c.in_progress, progress), SECTION, true))
    rows.push(line(' '))
    // The tick is a working session but no task, so it is named apart: `1 working (tick)`, `2 working (1 tick)`.
    // In-session subagents work too (counts.sh, display only), so they join the working count:
    // `?` stays `?`, never a number made of the part that was read.
    const inSession = c.state === 'ok' ? c.in_session_agents : []
    const working: N = c.working === null ? null : c.working + (c.state === 'ok' ? c.in_session : 0)
    const tick = c.tick !== null && c.tick > 0 && working !== null && c.tick <= working ? c.tick : 0
    const ticks = tick ? (tick === working ? ' (tick)' : ' (' + tick + ' tick)') : ''
    rows.push(row(seg('   '), seg(nstr(working) + ' working' + ticks, WORK), seg(' · ', MUTED), seg(nstr(c.idle) + ' idle', MUTED), seg(' · ', MUTED), seg(nstr(c.dead) + ' dead', NEEDS_YOU)))
    rows.push(line(' '))
    if (mine(progress).length === 0 && inSession.length === 0) rows.push(line(tick ? '   no task in progress — tick running' : '   nothing right now', MUTED))
    for (const { path, head, title: text } of mine(progress)) {
      const word = c.tasks === null ? '?' : c.tasks[path] || '—'
      const [title = '', ...more] = wrap(text, Math.max(1, W - cols(head)), ROW_LINES, Math.max(1, W - cols(head) - cols(word) - 2))
      rows.push(row(seg(head, WORK), seg(title, TEXT), seg(gap(cols(head) + cols(title) + cols(word))), seg(word, chip(LOOK[word] || MUTED))))
      for (const l of more) rows.push(row(seg(' '.repeat(cols(head))), seg(l, TEXT)))
    }
    // One row per in-session subagent, marked `in-session` where a task row names its session's word.
    for (const a of inSession) {
      const head = '   ' + a.type + '  ', word = 'in-session'
      const [title = '', ...more] = wrap(a.description || '—', Math.max(1, W - cols(head)), ROW_LINES, Math.max(1, W - cols(head) - cols(word) - 2))
      rows.push(row(seg(head, WORK), seg(title, TEXT), seg(gap(cols(head) + cols(title) + cols(word))), seg(word, chip(MUTED))))
      for (const l of more) rows.push(row(seg(' '.repeat(cols(head))), seg(l, TEXT)))
    }
    othersLine(progress)

    rows.push(line(' '))
    rows.push(line(' '))
    rows.push(heading('IN REVIEW', own(c.in_review, review), SECTION, true))
    rows.push(line(' '))
    if (mine(review).length === 0) rows.push(line('   none', MUTED))
    for (const { head, title: text, mark } of mine(review)) {
      const [title = '', ...more] = wrap(text, Math.max(1, W - cols(head)), ROW_LINES, Math.max(1, W - cols(head) - cols(mark)))
      rows.push(row(seg(head, WORK), seg(title, TEXT), ...(tints.size ? [seg(mark.slice(0, 2), MUTED), seg(mark.slice(2), chip(MUTED))] : [seg(mark, MUTED)])))
      for (const l of more) rows.push(row(seg(' '.repeat(cols(head))), seg(l, TEXT)))
    }
    othersLine(review)

    if (showNeed) {
      rows.push(line(' '))
      rows.push(line(' '))
      rows.push(heading('NEEDS YOU', b.itemsUnknown ? null : counts.need_you, NEEDS_YOU, true, needAge(now, b) && ' · refreshed ' + needAge(now, b)))
      rows.push(line(' '))
      const drawn = rendered ? needDraw(rendered, W, needTasks) : null
      for (const [i, { segs }] of (drawn ?? []).entries()) {
        const text = (part: NeedSeg[]) => row(...part.map(([s, k]) => seg(s, NEED_LOOK[k])))
        // Only a segment with something to copy is a button, so a URL beside it stays the terminal's to open.
        const parts: NeedSeg[][] = []
        for (const sg of segs.filter(([s]) => s)) {
          const last = parts[parts.length - 1]
          if (last && (last[0]![2] ?? '') === (sg[2] ?? '')) last.push(sg)
          else parts.push([sg])
        }
        let k = 0
        rows.push(!parts.some(part => part[0]![2]) ? text(segs) : pressRow(...parts.map(part => !part[0]![2] ? text(part)
          : copyBox('copy-need-' + i + (k++ ? '-' + (k - 1) : ''), part.reduce((n, [s]) => n + dw(s), 0), text(part), part[0]![2]!))))
      }
      if (!drawn && !b.itemsUnknown) rows.push(line(counts.need_you === 0 ? '   nothing' : '   /loopd:whats-up prints the rows', MUTED))
    }
  }

  rows.push(line(' '))
  rows.push(line('─'.repeat(W), LINE))
  rows.push(line(' '))
  shownFooter = footer(now)
  if (shownFooter && footRoom) rows.push(line(fit(shownFooter, W), MUTED))
  // A Button drops `color`; a coloured Text child is the kit's route to a coloured label.
  const label = (s: string, look: Record<string, unknown>) => ({ label: s, plain: true, children: [Text({ mono: true, ...look, children: [s] })] })
  rows.push(Box({
    // A gap of 1 under 43 columns, where 2 would push the three labels past the padding.
    key: 'buttons', flexDirection: 'row', columnGap: W >= 43 ? 2 : 1, children: [
      Button({
        key: 'answer', ...label('✎ Answer Questions', chip(ASK)),
        // The human pressed a button in their own session: one /loopd:answer run, queued
        // until the session is idle (the engine's own contract for a plugin's command.run).
        // Not awaited — a handler that waits for the run would block the press. Never on
        // a timer. A COMMAND run, not a prompt: the host refuses a `/` text as a prompt.
        onPress: () => {
          if (answerQueued) return
          answerQueued = true
          note = ''
          const done = async (err?: unknown) => {
            answerQueued = false
            if (err !== undefined) { note = 'answer refused: ' + (clean(err && (err as any).message ? (err as any).message : String(err)) || 'refused'); noteAt = await nowMs($) }
            try { $.ui.invalidate('ui.render') } catch { /* no surface to redraw */ }
          }
          let p: any = null
          try { p = $.command.run({ command: ANSWER }) } catch (err) { done(err); return }
          if (p && typeof p.then === 'function') p.then(() => done(), (err: unknown) => done(err ?? 'refused')); else done()
          try { $.ui.invalidate('ui.render') } catch { /* no surface to redraw */ }
        },
      }),
      Button({
        key: 'refresh', ...label('↻ Refresh', RULE),
        onPress: async () => {
          await refresh($, true)
          if (view === 'metrics') { await requestMetrics($); await refresh($, false) } else await requestQueue($)
          $.ui.invalidate('ui.render')
        },
      }),
      Button({
        key: 'close', ...label('✕ Close Pane', PLUM),
        // The same path as `/pane close`. A $.ui.close from a press did not reach this module's
        // own ui.close hook in the kit (2.1.322), so the poll is stopped here as well.
        onPress: async () => { try { await $.ui.close({ id: PANE }) } catch { /* already gone */ } stopPoll() },
      }),
    ],
  }))
  rows.push(line(' '))
  // Below the buttons, so they never move. A refused submit is said, not swallowed (convention 12).
  const info = noteLive(now) ? note : answerQueued ? 'answer queued' : view === 'projects' && queueLine ? queueLine : kind === 'ok' && countsGone() ? 'counts unavailable — run /loopd:init' : ''
  if (info) for (const l of info === queueLine ? wrap(info, W, ROW_LINES) : [fit(info, W)]) rows.push(line(l, MUTED))
  if (updateDue()) {
    const cmd = (s: string) => seg(s, chip({ ...HINT, bold: true }))
    const head = 'Update available! Run: ', one = '/' + UPDATE, two = '/reload-plugins'
    if (cols(head + one + ', then ' + two) <= W) rows.push(row(seg(head, HINT), cmd(one), seg(', then ', HINT), cmd(two)))
    else {
      if (cols(head + one + ',') <= W) rows.push(row(seg(head, HINT), cmd(one), seg(',', HINT)))
      else rows.push(line(head.trimEnd(), HINT), row(cmd(one), seg(',', HINT)))
      rows.push(row(seg('then ', HINT), cmd(two)))
    }
  }

  return Box({ mono: true, flexDirection: 'column', paddingLeft: PAD, paddingRight: PAD, children: rows })
}

// ---------------------------------------------------------------- simple mode
// An inbox, top to bottom: questions, stuck tasks a person can clear, stuck tasks we are
// on, progress. One order rule, board-serve.sh's rank(): oldest task `timestamp:` first,
// then slug, then task id, then Q<n> within the task; undated last.
type Question = { label: string; text: string; options: string[]; first: boolean }
type Item = { slug: string; file: string; mtimeMs: number; title: string; status: string; ts: number; stall: number; questions: Question[]; unreadable: boolean }
type Simple = { slug: string; title: string; autonomy: string; ts: number; finished: boolean; done: number; total: number; items: Item[] }
type Doc = { title: string; status: string; autonomy: string; timestamp: string; stall: string; open: string[] | null; body: string } | null
type Held = { kind: 'answer' | 'later'; mtimeMs: number; laterMtime: number; at: number; text: string }
type Entry = { p: Simple; it: Item; q: Question; id: string; later: number }

const UNBLOCK = ANSWER
// answer.sh's `later` record, AB_ANSWER_LATER in bundle-paths.sh: one `<task path>#Q<n>` a line.
const LATER = '.loopd/.answer-later'
let simple: Simple[] = []
let docs = new Map<string, { mtimeMs: number; doc: Doc }>()
let sig = ''             // names and mtimes of every file the last scan saw; a change redraws
let later: string[] = []
let laterMtime = -1      // -1 = no file; -2 = a read failed, so the next scan reads again
let sending = ''         // the run that is queued; '' = none, and only then does a key act
let sendLine = ''        // what the open card shows while it is
let sendNote = ''        // the line drawn after a run: a confirmation naming its code, or a refusal
// The run resolves once the command is queued, before answer.sh has written (measured on
// 2.1.300), so an answered question is held until its document's mtime moves (a deferred
// one until the later file's does), or until a turn that started after the press completes
// without moving it (answer.sh refused).
let held = new Map<string, Held>()
// The pane's colours: a pastel palette (owner, 2026-11-11), trialled here before the rest of
// loopd. Rose for a row only a person can clear, green for sent and finished (unchanged,
// plugin/themes/loopd.json success); peach for the bundle name and PROJECTS, sky for work and
// active, teal for a bar's done part, deep blue for the rules and a bar's open part; the text
// white and grey for quiet, as before. The buttons take the muted three: teal Answer, deep blue
// Refresh, plum Close. Text is the theme's own `text`, so it reads on a light pane too; behind every
// other Metrics figure a fixed dark slate, whose values keep the white they need on it.
const NEEDS_YOU = { color: '#DA627D' }
const DONE = { color: '#76d6a4' }
const HEAD = { color: '#FCA17D' }
const WORK = { color: '#86BBD8' }
const FILL = { color: '#06969A' }
const TEXT = { color: 'text' }
const MUTED = { color: '#6c7488' }
const RULE = { color: '#33658A' }
const PLUM = { color: '#9A348E' }
const SHADE = { backgroundColor: '#2c2f37' }
const ON_SHADE = { color: '#f5f5f5' }
// The mark's own two, cli-theme.sh's T_PINK and T_BLUE in truecolour.
const GATE = { color: '#ff7ac2' }
const TUBE = { color: '#5ea2ff' }
const HINT = { color: '#ff7ac2' }
// Looks that share a dark colour above and part on a light ground.
const SECTION = { color: '#86BBD8' }
const CLOSED = { color: '#6c7488' }
const LINE = { color: '#33658A' }
const ASK = { color: '#06969A' }
const NEED_LOOK = { id: MUTED, verb: NEEDS_YOU, title: { ...TEXT, bold: true }, text: TEXT, token: ASK, muted: MUTED }
// On a light ground, Option A-pastel and the friendlier-light grant (owner, 2026-11-30): each text at least
// 4.5:1 on #ffffff, on #F3F3F1 and on its own tint, a tint only ever a background, the rules a #e2e6ed hairline,
// and the Metrics band the muted tint under the theme's text. On the desktop app, theme keys: it reads no plugin
// theme and tells a plugin nothing of its appearance, but paints a key in its own light or dark palette. The mark stays.
type Ground = 'dark' | 'light' | 'host'
const LIGHT: Array<[Record<string, string>, string, string, string, string?]> = [
  [NEEDS_YOU, 'color', '#b02a70', 'error', '#fce6f0'], [HINT, 'color', '#b02a70', 'error', '#fce6f0'],
  [ASK, 'color', '#b02a70', 'error', '#fce6f0'], [DONE, 'color', '#18794c', 'success', '#e2f3e8'],
  [CLOSED, 'color', '#18794c', 'inactive', '#e2f3e8'], [HEAD, 'color', '#9a3f22', 'claude', '#fbeae3'],
  [SECTION, 'color', '#9a3f22', 'claude'], [WORK, 'color', '#2457c0', 'suggestion', '#e5edfc'],
  [FILL, 'color', '#04706b', 'success', '#dff3f1'], [MUTED, 'color', '#566072', 'inactive', '#eef0f4'],
  [RULE, 'color', '#566072', 'inactive'], [PLUM, 'color', '#566072', 'inactive'], [LINE, 'color', '#e2e6ed', 'subtle'],
  [SHADE, 'backgroundColor', '#eef0f4', 'transparent'], [ON_SHADE, 'color', 'text', 'text']]
const SETS = LIGHT.map(([look, key, light, host, tint]) => [look, key, look[key]!, light, host, tint] as const)
let tints = new Map<string, string>()
function paint(ground: Ground): void {
  for (const [look, key, dark, lite, host] of SETS) look[key] = ground === 'light' ? lite : ground === 'host' ? host : dark
  tints = new Map(ground === 'light' ? SETS.flatMap(([, , , lite, , tint]) => tint ? [[lite, tint] as [string, string]] : []) : [])
}
// A status chip, the hint's commands, the Answer button: the role's tint behind the text on a light ground.
function chip(look: Record<string, unknown>): Record<string, unknown> {
  const t = tints.get(look.color as string)
  return t ? { ...look, backgroundColor: t } : look
}
// The desktop app paints the host set. Elsewhere the theme /theme selected: a built-in light one or this plugin's
// loopd-light is light; anything else, `auto` included, is dark.
async function ground($: any, e: any): Promise<Ground> {
  if (e && e.surface === 'desktop') return 'host'
  let s: any = null
  try { s = await $.settings.read() } catch { s = null }
  const t = s && typeof s === 'object' ? s.theme : null
  return typeof t === 'string' && /^(light(-ansi|-daltonized)?|custom:[^:]+:loopd-light)$/.test(t) ? 'light' : 'dark'
}
const STUCK_KEYS = ['c', 'd', 'e']

// AB_NEW_PROJECT_FORM in bundle-paths.sh: new-project-form.sh writes it and its ✗ marks; the pane only draws it.
const FORM_FILE = '.loopd/.new-project/form.json'
const FIELDS = [['title', 'Title', 'a short name'], ['what', 'What', 'what it should do, in a line'],
  ['whom', 'For whom', 'who needs it'], ['done', 'Done when', 'how you will know; separate several with ;'],
  ['repo', 'Target repo', 'owner/name']] as const
type Form = { fields: Record<string, string>; errors: Record<string, string> }
let pform: Form | null = null
let formBroken = false
let formMtime = -1       // -1 = no form open; -2 = a read failed, so the next scan reads again
let formSkip = -3        // the mtime of a form already turned into a project, drawn as the board
// A form command is held, like an answer, until the form file moves or its turn ends unmoved.
let formHeld: { kind: 'open' | 'fill' | 'cancel'; at: number; mtimeMs: number; n: number; text: string } | null = null
let creating: { at: number; slugs: Set<string>; title: string; mtimeMs: number } | null = null
let createNote = ''

function readForm(text: unknown): Form | null {
  if (typeof text !== 'string') return null
  let j: unknown
  try { j = JSON.parse(text) } catch { return null }
  const o = obj(j), f = o && obj(o.fields)
  if (!f) return null
  const e = obj(o!.errors) || {}
  const out: Form = { fields: {}, errors: {} }
  for (const [k] of FIELDS) { out.fields[k] = str(f[k]); if (str(e[k])) out.errors[k] = str(e[k]) }
  return out
}

// The YAML subset fold-answers.sh's --list reads (a flow or block list of scalars, its
// escapes only). Anything else is null, drawn as "could not read" — never a guess.
const ESC: Record<string, string> = { n: '\n', t: '\t', '"': '"', '\\': '\\', '/': '/' }
function quoted(s: string, i: number): [string, number] | null {
  const q = s[i]; let out = ''; i += 1
  while (i < s.length) {
    const c = s[i]
    if (q === '"' && c === '\\') { const e = ESC[s[i + 1] ?? '']; if (e === undefined) return null; out += e; i += 2; continue }
    if (c === q) { if (q === "'" && s[i + 1] === "'") { out += "'"; i += 2; continue } return [out, i + 1] }
    out += c; i += 1
  }
  return null
}
function scalar(field: string | undefined): string {
  if (field === undefined) return ''
  const v = field.trim()
  if (v[0] === '"' || v[0] === "'") { const r = quoted(v, 0); return r ? r[0] : '' }
  return (v.split(/[ \t]#/)[0] ?? '').trim()
}
function list(fm: string, at: number): string[] | null {
  const rest = fm.slice(at)
  const lead = rest.match(/^[ \t]*/)![0].length
  const out: string[] = []
  if (rest[lead] === '[') {
    let i = lead + 1
    for (;;) {
      while (i < rest.length && /[ \t\n,]/.test(rest.charAt(i))) i += 1
      if (i >= rest.length) return null
      if (rest[i] === ']') return out
      if (rest[i] === '"' || rest[i] === "'") { const r = quoted(rest, i); if (!r) return null; out.push(r[0]); i = r[1]; continue }
      let j = i; while (j < rest.length && !/[,\]\n]/.test(rest.charAt(j))) j += 1
      const v = rest.slice(i, j).trim(); if (v) out.push(v); i = j
    }
  }
  const lines = rest.split('\n')
  const head = (lines[0] ?? '').trim()
  if (head && head[0] !== '#') return null
  for (const l of lines.slice(1)) {
    const m = l.match(/^[ \t]+-(?:[ \t]+|$)/)
    if (!m) { if (!l.trim()) continue; if (/^[ \t]/.test(l)) return null; break }
    const v = l.slice(m[0].length)
    if (v[0] === '"' || v[0] === "'") { const r = quoted(v, 0); if (!r) return null; out.push(r[0]) } else out.push((v.split(/[ \t]#/)[0] ?? '').trim())
  }
  return out
}
function parse(text: string): Doc {
  if (!text.startsWith('---\n')) return null
  const end = text.indexOf('\n---', 3)
  if (end < 0) return null
  const fm = text.slice(4, end + 1)
  const oq = fm.match(/^open_questions:/m)
  return {
    title: scalar((fm.match(/^title:(.*)$/m) || [])[1]),
    status: scalar((fm.match(/^status:(.*)$/m) || [])[1]),
    autonomy: scalar((fm.match(/^autonomy:(.*)$/m) || [])[1]),
    timestamp: scalar((fm.match(/^timestamp:(.*)$/m) || [])[1]),
    stall: scalar((fm.match(/^stall_count:(.*)$/m) || [])[1]),
    open: oq ? list(fm, oq.index! + oq[0].length) : [],
    body: text.slice(end + 4),
  }
}
// The `### Q<n>` block, read as answer.sh reads it: lines up to the next h1–h3, a bare
// `Name:` line switches field, options are `n. text` numbered 1 up without a gap.
// Option 1 is the recommendation (SCHEMA.md → "Question details").
function qblock(body: string, label: string): string[] {
  const lines = body.split('\n')
  const at = lines.findIndex(l => /^###\s+/.test(l) && l.replace(/^###\s+/, '').trim() === label)
  const opts: Record<number, string> = {}
  let field = ''
  if (at >= 0) {
    for (const l of lines.slice(at + 1)) {
      if (/^#{1,3}\s/.test(l)) break
      const f = l.match(/^(\w+):\s*$/)
      if (f) { field = f[1] ?? ''; continue }
      const o = field === 'Options' ? l.match(/^\s*(\d+)\.\s+(.*\S)/) : null
      if (o) opts[parseInt(o[1] ?? '', 10)] = o[2] ?? ''
    }
  }
  const options: string[] = []
  while (opts[options.length + 1] !== undefined) options.push(clean(opts[options.length + 1]))
  return options
}
function questions(d: Doc): Question[] {
  const out: Question[] = []
  for (const e of (d && d.open) || []) {
    const cut = e.lastIndexOf(' --- ')
    if (cut >= 0 && e.slice(cut + 5).trim()) continue
    const m = e.match(/^(Q[0-9]+):\s*/)
    const label = m ? m[1] ?? '' : ''
    const text = clean((m ? e.slice(m[0].length) : e).replace(/ ---\s*$/, ''))
    out.push({ label, text, options: label ? qblock(d!.body, label) : [], first: out.length === 0 })
  }
  return out
}
function when(v: string): number { const t = Date.parse(v); return isFinite(t) ? t : NaN }

// A name that goes into the command line the answer runs as: nothing a shell or the
// skill's argument split could read as more than one word.
const SAFE = /^[A-Za-z0-9][A-Za-z0-9._-]*$/
async function entries($: any, path: string): Promise<{ name: string; kind: string; mtimeMs: number }[]> {
  try { const r = await $.fs.list(path); return Array.isArray(r) ? r : [] } catch { return [] }
}
async function doc($: any, path: string, mtimeMs: number): Promise<Doc> {
  const hit = docs.get(path)
  if (hit && hit.mtimeMs === mtimeMs) return hit.doc
  let text: unknown = null
  try { text = await $.fs.read(path) } catch { text = null }
  reads += 1
  if (typeof text !== 'string') return null
  const d = parse(text)
  docs.set(path, { mtimeMs, doc: d })
  return d
}

async function refreshSimple($: any): Promise<boolean> {
  const at = await paneRoot($)
  await refreshDispatch($, at.root)
  if (at.cwd === null) { const was = kind; kind = 'malformed'; detail = 'cannot read the working directory'; return was !== kind }
  if (!at.root) { const was = kind; kind = 'not-bundle'; detail = 'not a loopd bundle — no ' + CONFIG + ' in ' + clean(at.cwd); simple = []; return was !== kind }
  const root = at.root
  const next: Simple[] = []
  const seen = new Map<string, { mtimeMs: number; doc: Doc }>()
  let s = ''
  for (const p of await entries($, root + '/' + PROJECTS_DIR)) {
    if (p.kind !== 'dir' || !SAFE.test(p.name)) continue
    const pdir = root + '/' + PROJECTS_DIR + '/' + p.name
    const files = await entries($, pdir)
    const pf = files.find(f => f.name === PROJECT_FILE && f.kind === 'file')
    const pd = pf ? await doc($, pdir + '/' + PROJECT_FILE, pf.mtimeMs) : null
    if (pf) { const c = docs.get(pdir + '/' + PROJECT_FILE); if (c) seen.set(pdir + '/' + PROJECT_FILE, c); s += pdir + ':' + pf.mtimeMs + (c ? ';' : '!;') }
    if (pd && pd.status === 'cancelled') continue
    const row: Simple = { slug: p.name, title: (pd && clean(pd.title)) || p.name, autonomy: pd ? pd.autonomy : '', ts: when(pd ? pd.timestamp : ''),
      finished: !!pd && pd.status === 'done', done: 0, total: 0, items: [] }
    next.push(row)
    if (row.finished) continue
    for (const t of await entries($, pdir + '/' + TASKS_DIR)) {
      if (t.kind !== 'file' || !t.name.endsWith(TASK_SUFFIX) || !SAFE.test(t.name)) continue
      const path = pdir + '/' + TASKS_DIR + '/' + t.name
      const d = await doc($, path, t.mtimeMs)
      const c = docs.get(path)
      if (c) seen.set(path, c)
      s += path + ':' + t.mtimeMs + (c ? ';' : '!;')
      const status = d ? d.status : ''
      if (status === 'cancelled') continue
      row.total += 1
      if (status === 'done') row.done += 1
      row.items.push({ slug: p.name, file: t.name, mtimeMs: t.mtimeMs, title: (d && clean(d.title)) || t.name, status, ts: when(d ? d.timestamp : ''),
        stall: toint(d ? d.stall : ''), questions: questions(d), unreadable: !d || d.open === null })
    }
    if (row.total > 0 && row.done === row.total) row.finished = true
  }
  docs = seen
  let st: any = null
  try { st = await $.fs.stat(root + '/' + LATER) } catch { st = null }
  const lm = st && st.kind === 'file' && typeof st.mtimeMs === 'number' ? st.mtimeMs : -1
  if (lm !== laterMtime) {
    let text: unknown = ''
    if (lm >= 0) { try { text = await $.fs.read(root + '/' + LATER) } catch { text = null } reads += 1 }
    later = typeof text === 'string' ? text.split('\n').map(l => clean(l)).filter(Boolean) : []
    laterMtime = typeof text === 'string' ? lm : -2
  }
  s += LATER + ':' + laterMtime + ';'
  let fst: any = null
  try { fst = await $.fs.stat(root + '/' + FORM_FILE) } catch { fst = null }
  const fm = fst && fst.kind === 'file' && typeof fst.mtimeMs === 'number' ? fst.mtimeMs : -1
  if (fm !== formMtime) {
    let text: unknown = null
    if (fm >= 0) { try { text = await $.fs.read(root + '/' + FORM_FILE) } catch { text = null } reads += 1 }
    pform = fm >= 0 ? readForm(text) : null
    formBroken = fm >= 0 && !pform
    formMtime = fm < 0 ? -1 : typeof text === 'string' ? fm : -2
  }
  s += FORM_FILE + ':' + formMtime + ';'
  s += DISPATCH + ':' + dispatch.mtimeMs + ';'
  if (formHeld && formMtime !== formHeld.mtimeMs) {
    if (formHeld.kind === 'cancel') createNote = 'Cancelled — nothing saved.'
    formHeld = null
  }
  const live = new Map<string, Held>()
  for (const r of next) for (const it of r.items) for (const q of it.questions) {
    const id = it.slug + '/' + it.file + '#' + q.label, h = held.get(id)
    if (h && (h.kind === 'later' ? h.laterMtime === laterMtime : h.mtimeMs === it.mtimeMs)) live.set(id, h)
  }
  held = live
  if (creating) {
    const made = next.find(r => r.autonomy && r.title === creating!.title && !creating!.slugs.has(r.slug))
    if (made) {
      createNote = 'Created "' + made.title + '". ' + (made.autonomy === 'yolo' ? 'Its first questions will appear here.' : 'It moves only as far as the operator approves.')
      creating = null
      formSkip = formMtime
    } else if (formMtime !== creating.mtimeMs && pform && Object.keys(pform.errors).length) creating = null
  }
  const was = kind
  kind = 'ok'; detail = ''; simple = next
  if (s === sig && was === 'ok') return false
  sig = s
  return true
}

function taskPath(it: Item): string { return PROJECTS_DIR + '/' + it.slug + '/' + TASKS_DIR + '/' + it.file }
// The one order rule, key for key with board-serve.sh: tasks sharing a timestamp (every
// task one scaffold writes) must not interleave. Never a subtraction on qn: Infinity - Infinity is NaN.
function order(a: { ts: number; qn: number; slug: string; file: string }, b: typeof a): number {
  const ad = isNaN(a.ts), bd = isNaN(b.ts)
  if (ad !== bd) return ad ? 1 : -1
  if (!ad && a.ts !== b.ts) return a.ts < b.ts ? -1 : 1
  if (a.slug !== b.slug) return a.slug < b.slug ? -1 : 1
  if (a.file !== b.file) return a.file < b.file ? -1 : 1
  return a.qn === b.qn ? 0 : a.qn < b.qn ? -1 : 1
}
function qn(q: Question): number { return q.label ? parseInt(q.label.slice(1), 10) : Infinity }
// Every open question, in the order the inbox draws them: the rule above, then whatever
// `later` deferred, in the order it was deferred.
function inbox(): Entry[] {
  const out: Entry[] = []
  for (const p of simple) for (const it of p.items) for (const q of it.questions) {
    const id = it.slug + '/' + it.file + '#' + q.label, h = held.get(id)
    const at = q.label ? later.indexOf(taskPath(it) + '#' + q.label) : -1
    out.push({ p, it, q, id, later: h && h.kind === 'later' ? later.length : at })
  }
  const key = (e: Entry) => ({ ts: e.it.ts, qn: qn(e.q), slug: e.it.slug, file: e.it.file })
  return out.sort((a, b) => (a.later < 0) !== (b.later < 0) ? (a.later < 0 ? -1 : 1)
    : a.later >= 0 && a.later !== b.later ? a.later - b.later : order(key(a), key(b)))
}
function tasks(pick: (it: Item) => boolean): { p: Simple; it: Item }[] {
  const out: { p: Simple; it: Item }[] = []
  for (const p of simple) for (const it of p.items) if (pick(it)) out.push({ p, it })
  return out.sort((a, b) => order({ ts: a.it.ts, qn: 0, slug: a.it.slug, file: a.it.file }, { ts: b.it.ts, qn: 0, slug: b.it.slug, file: b.it.file }))
}
const helps = (it: Item) => it.status === 'blocked'
const onIt = (it: Item) => (it.status === 'in-progress' || it.status === 'in-review') && it.stall >= 1

function bar(done: number, total: number): string {
  const w = 10, f = total > 0 ? Math.round((done / total) * w) : 0
  return '█'.repeat(f) + '░'.repeat(w - f) + ' ' + done + '/' + total + ' done'
}
function why(err: unknown): string { return clean(err && (err as any).message ? (err as any).message : String(err)) || 'refused' }

// One slash command per press, and none while another is queued: `sending` is set before
// the first await, so a second key pressed in that window runs nothing.
function run($: any, command: string, args: string, after: (err?: unknown) => void): void {
  const fin = async (err?: unknown) => {
    sending = ''; sendLine = ''
    after(err)
    try { await refreshSimple($) } catch { /* the next poll reads again */ }
    try { $.ui.invalidate('ui.render') } catch { /* no surface to redraw */ }
  }
  let p: any = null
  try { p = $.command.run({ command, args }) } catch (err) { void fin(err); return }
  if (p && typeof p.then === 'function') p.then(() => fin(), (err: unknown) => fin(err ?? 'refused')); else void fin()
  try { $.ui.invalidate('ui.render') } catch { /* no surface to redraw */ }
}

async function send($: any, e: Entry, reply: string): Promise<void> {
  if (sending || !reply) return
  const { p, it, q } = e
  const code = q.label || 'the question'
  sending = e.id
  sendLine = reply === 'later' ? 'Moving ' + code + ' to the end…' : reply === 'more' ? 'Asking for more on ' + code + '…' : 'Sending your answer to ' + code + '…'
  sendNote = ''
  const lm = laterMtime
  let at = 0
  try { at = await $.clock.now() } catch { at = 0 }
  run($, ANSWER, taskPath(it) + (q.label ? ' ' + q.label : '') + ' ' + reply, (err?: unknown) => {
    if (err !== undefined) { sendNote = 'Could not send that answer: ' + why(err); return }
    if (reply === 'more') { sendNote = 'More on ' + code + ' is in the conversation.'; return }
    held.set(e.id, { kind: reply === 'later' ? 'later' : 'answer', mtimeMs: it.mtimeMs, laterMtime: lm, at, text: q.text })
    sendNote = reply === 'later' ? '↷ ' + code + ' moved to the end. We\'ll bring it back after the others.'
      : '✓ Sent your answer to ' + code + ' · ' + p.title + ' · ' + it.title
  })
}

function unblock($: any, p: Simple, it: Item): void {
  if (sending) return
  sending = 'unblock:' + it.slug + '/' + it.file
  sendLine = 'Opening "' + it.title + '" in the conversation…'
  sendNote = ''
  run($, UNBLOCK, taskPath(it), (err?: unknown) => {
    sendNote = err !== undefined ? 'Could not start unblocking "' + it.title + '": ' + why(err)
      : 'Unblocking "' + it.title + '" in ' + p.title + ' — answer in the conversation.'
  })
}

function q(s: string): string { return '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"' }

// One /loopd:new-project run for the form: `sending` covers the press until it is queued,
// `formHeld` (or `creating`, for submit) until the form file or the bundle moves.
async function formRun($: any, kind: 'open' | 'fill' | 'cancel' | 'submit', args: string, n = 0, text = ''): Promise<void> {
  if (sending || formHeld || creating) return
  sending = 'form'
  sendNote = ''; createNote = ''
  let at = 0
  try { at = await $.clock.now() } catch { at = 0 }
  if (kind === 'submit') creating = { at, slugs: new Set(simple.map(p => p.slug)), title: pform ? pform.fields.title ?? '' : '', mtimeMs: formMtime }
  else formHeld = { kind, at, mtimeMs: formMtime, n, text }
  run($, NEW_PROJECT, args, (err?: unknown) => {
    if (err === undefined) return
    formHeld = null; creating = null
    createNote = (kind === 'submit' ? 'Could not create the project: ' : 'Could not reach the form: ') + why(err)
  })
}
function fillFrom($: any, v: string): void {
  const m = clean(v).match(/^([1-5])\s+(.*\S)$/)
  if (!m || m[1] === undefined || m[2] === undefined) { createNote = 'Start with the field\'s number, 1 to 5, then the text.'; $.ui.invalidate('ui.render'); return }
  void formRun($, 'fill', m[1] + ' ' + q(m[2]), parseInt(m[1], 10), m[2])
}

function drawForm($: any, e: any, rows: any[]): void {
  const { Text, Button, Box, Input } = $.ui.resolve(e)
  const line = (s: string, props: Record<string, unknown> = {}) => Text({ ...props, children: [s] })
  if (!pform) {
    rows.push(line('Could not read the new project form — Cancel removes it.', { dimColor: true }))
  } else {
    const filled = FIELDS.filter(([k]) => pform!.fields[k]).length, fix = Object.keys(pform.errors).length
    rows.push(line('New project · ' + (fix ? fix + (fix === 1 ? ' thing' : ' things') + ' to fix' : filled + ' of ' + FIELDS.length + ' filled'), { bold: true, ...(fix ? NEEDS_YOU : {}) }))
    rows.push(line('Type each answer in the box below, starting with its number, then press Enter.', { dimColor: true }))
    FIELDS.forEach(([k, label, hint], i) => {
      const saving = formHeld && formHeld.kind === 'fill' && formHeld.n === i + 1
      const v = saving ? formHeld!.text + ' · saving…' : pform!.fields[k]
      rows.push(line('  ' + (i + 1) + ' ' + label + ': ' + (v || 'e.g. ' + hint), v && !saving ? {} : { dimColor: true }))
      if (pform!.errors[k] && !saving) rows.push(line('    ✗ ' + pform!.errors[k], NEEDS_YOU))
    })
  }
  if (sending || formHeld || creating) { rows.push(line('  Waiting for the form to update…', { dimColor: true })); return }
  if (pform && Input) rows.push(Input({ key: 'form-text', placeholder: 'e.g. 1 Newsletter signup', submitLabel: 'fill', onSubmit: (v: string) => fillFrom($, v) }))
  rows.push(Box({ flexDirection: 'row', columnGap: 2, children: [
    ...(pform ? [Button({ key: 'form-submit', label: 'Start the project', hotkey: 'y', onPress: () => formRun($, 'submit', 'submit') })] : []),
    Button({ key: 'form-cancel', label: 'Cancel', hotkey: 'x', onPress: () => formRun($, 'cancel', 'cancel') }),
  ] }))
}

function drawSimple($: any, e: any, now: number): any {
  const { Box, Text, Button, Input } = $.ui.resolve(e)
  const line = (s: string, props: Record<string, unknown> = {}) => Text({ ...props, children: [s] })
  const rows: any[] = []
  shownFooter = footer(now)
  if (kind !== 'ok') {
    rows.push(line(kind === 'unread' ? 'loopd: reading…' : detail, { dimColor: kind === 'unread' }))
  } else {
    if (sendNote) rows.push(line(sendNote, sendNote.startsWith('✓') ? DONE : { dimColor: true }))
    if (createNote) rows.push(line(createNote, { dimColor: true }))
    if ((pform || formBroken) && !creating && formMtime !== formSkip && !(formHeld && formHeld.kind === 'open')) {
      drawForm($, e, rows)
      rows.push(line(' '))
      rows.push(Button({ key: 'refresh', label: 'Refresh', hotkey: 'r', onPress: async () => { await refreshSimple($); $.ui.invalidate('ui.render') } }))
      return Box({ flexDirection: 'column', children: rows })
    }

    rows.push(line('Questions for you', { bold: true }))
    const all = inbox()
    const waiting = all.filter(x => !held.has(x.id) || held.get(x.id)!.kind === 'later')
    const open = sending ? undefined : waiting.find(x => x.q.label || x.q.first)
    if (sendLine) rows.push(line('  ' + sendLine, { dimColor: true }))
    if (open) {
      const { p, it, q } = open
      rows.push(line(' '))
      rows.push(line('  ' + (q.label ? q.label + ' · ' : '') + p.title + ' · ' + it.title, { dimColor: true }))
      rows.push(line('  ' + q.text, { bold: true, ...NEEDS_YOU }))
      q.options.forEach((o, i) => rows.push(Button({ key: 'open-opt' + (i + 1), label: i === 0 ? 'Recommended: ' + o : o,
        ...(i < 9 ? { hotkey: String(i + 1) } : {}), onPress: () => send($, open, String(i + 1)) })))
      if (Input) rows.push(Input({ key: 'open-text', placeholder: 'or type your own answer', submitLabel: 'send',
        onSubmit: (v: string) => { const t = clean(v); if (t) send($, open, '--text ' + t) } }))
      rows.push(Box({ flexDirection: 'row', columnGap: 2, children: [
        Button({ key: 'open-more', label: 'More', hotkey: 'm', onPress: () => send($, open, 'more') }),
        ...(q.label ? [Button({ key: 'open-later', label: 'Later', hotkey: 'l', onPress: () => send($, open, 'later') })] : []),
      ] }))
    }
    const rest = waiting.filter(x => x !== open)
    if (open && rest.length) rows.push(line('  ' + rest.length + ' more ' + (rest.length === 1 ? 'question' : 'questions') + ' after this', { dimColor: true }))
    if (rest.length) rows.push(line(' '))
    for (const x of rest) rows.push(line('  ' + (x.q.label ? x.q.label + ' · ' : '') + x.p.title + ' · ' + x.q.text + (x.later >= 0 ? ' · later' : ''), { dimColor: true }))
    for (const p of simple) for (const it of p.items) if (it.unreadable) rows.push(line('  Could not read the questions in "' + it.title + '" (' + p.title + ').', { dimColor: true }))
    if (all.length === 0) rows.push(line('No open questions.', { dimColor: true }))

    const help = tasks(helps)
    if (help.length) {
      rows.push(line(' '))
      rows.push(line('Stuck — you can help', { bold: true }))
      help.forEach(({ p, it }, i) => {
        rows.push(line('  Unblock "' + it.title + '" in ' + p.title + ': it cannot move until you do.', NEEDS_YOU))
        if (!sending) rows.push(Button({ key: 'unblock-' + (i + 1), label: 'Unblock it', ...(i < STUCK_KEYS.length ? { hotkey: STUCK_KEYS[i] } : {}), onPress: () => unblock($, p, it) }))
      })
    }
    const quiet = tasks(it => !helps(it) && onIt(it))
    if (quiet.length) {
      rows.push(line(' '))
      rows.push(line('Stuck — we\'re on it', { bold: true }))
      for (const { p, it } of quiet) rows.push(line('  "' + it.title + '" in ' + p.title + ': nothing for you to do, we\'re on it.', { dimColor: true }))
    }

    rows.push(line(' '))
    rows.push(line('Progress', { bold: true }))
    const made = [...simple].sort((a, b) => order({ ts: a.ts, qn: 0, slug: a.slug, file: '' }, { ts: b.ts, qn: 0, slug: b.slug, file: '' }))
    if (made.length === 0) rows.push(line('No projects yet.', { dimColor: true }))
    for (const p of made) if (!p.finished) rows.push(line('  ' + bar(p.done, p.total) + ' · ' + p.title))
    const fin = made.filter(p => p.finished)
    if (fin.length) rows.push(line('  ✓ Finished: ' + fin.map(p => p.title).join(', '), DONE))

    rows.push(line(' '))
    if (creating) rows.push(line('Creating "' + creating.title + '"…', { dimColor: true }))
    else if (formHeld && formHeld.kind === 'open') rows.push(line('Opening the new project form…', { dimColor: true }))
    else if (!sending) rows.push(Button({ key: 'new-project', label: simple.length ? 'New project' : 'Start your first project', hotkey: 'n', onPress: () => formRun($, 'open', '') }))
  }
  rows.push(line(' '))
  if (kind === 'ok' && shownFooter) rows.push(line(shownFooter, { dimColor: true }))
  rows.push(Button({ key: 'refresh', label: 'Refresh', hotkey: 'r', onPress: async () => { await refreshSimple($); $.ui.invalidate('ui.render') } }))
  return Box({ flexDirection: 'column', children: rows })
}

// A main-loop turn that started after a held answer's press is that answer's turn (a plugin's
// command runs once the session is idle); if it ends with the document unmoved, release it.
async function settle($: any, e: any): Promise<void> {
  if (MODE !== 'simple' || (held.size === 0 && !creating && !formHeld) || (e && e.agentId)) return
  const started = (await $.clock.now()) - toint(e && e.durationMs)
  await refreshSimple($)
  if (creating && started >= creating.at) { creating = null; createNote = 'The project was not created — the conversation says why.' }
  if (formHeld && started >= formHeld.at) { formHeld = null; createNote = 'The form did not change — see the conversation.' }
  let dropped = ''
  for (const [id, h] of held) if (started >= h.at) { held.delete(id); dropped = h.text }
  if (dropped) sendNote = 'Your answer to "' + dropped + '" did not change the task — see the conversation, then answer again.'
  $.ui.invalidate('ui.render')
}

function summarySimple(): string {
  if (kind !== 'ok') return detail
  return 'loopd: ' + simple.length + ' project(s) · ' + inbox().length + ' question(s) for you · ' + tasks(helps).length + ' blocked'
}

// The poll redraws when a file it reads moved, or when the age the header shows would
// change; it never runs or submits anything. It starts with the pane — on /pane, or on the
// first draw after a reload, which starts this module over with the pane still up — and
// ends with it (ui.close below). Through 4.13.1 only /pane started it, so a /reload-plugins
// left a placed pane that never polled again: Refresh was then the only way to move it.
function startPoll($: any): void {
  if (timer) return
  try {
    timer = $.clock.every(POLL_MS, async () => {
      const moved = await reread($, false), now = await nowMs($)
      if (moved || (MODE === 'operator' && ageKey(now) !== shownAge) || footer(now) !== shownFooter) {
        try { $.ui.invalidate('ui.render') } catch { /* no surface to redraw */ }
      }
    })
  } catch { timer = null }
}

function stopPoll(): void {
  open = false
  if (timer) { try { timer.cancel() } catch { /* already gone */ } timer = null }
}

// true when what the pane draws may have changed.
async function reread($: any, force: boolean): Promise<boolean> {
  if (MODE === 'simple') return refreshSimple($)
  const before = reads; await refresh($, force); return reads !== before
}

// session.start: `immediate` so /pane opens while a turn is streaming. A taken name throws
// and would skip the rest of the hook, so it is caught and said once, where someone can see it.
async function paneStart($: any, e: any): Promise<void> {
  try {
    await $.command.register({ name: COMMAND, description: 'Draw this bundle\'s loopd board in a pane', immediate: true })
  } catch (err: any) {
    if (e && e.isInteractive === true) $.ui.log('/' + COMMAND + ' not registered: ' + clean(err && err.message ? err.message : String(err)))
  }
}
// turn.complete: release a held answer whose own turn ended with its document unmoved.
async function paneTurn($: any, e: any): Promise<void> {
  try { await settle($, e) } catch { /* the next poll reads again */ }
}

function registerPane(on: any) {
  on('command.run', { command: COMMAND }, async ($: any, e: any) => {
    // A toggle. Closing goes through $.ui.close, so the ui.close hook below cancels the
    // poll exactly as the pane's own × does.
    const close = clean(e && e.args).toLowerCase() === 'close'
    if (open || close) {
      if (open) { try { await $.ui.close({ id: PANE }) } catch { /* already gone */ } }
      return {}
    }
    view = 'projects'
    await reread($, true)
    let placed = false
    try { const r = await $.ui.open({ id: PANE, title: TITLE }); placed = !!(r && r.isPlaced === true) } catch { placed = false }
    open = placed
    startPoll($)
    // Where no surface draws a pane (a narrow terminal, a `-p` run), one transcript line.
    if (!placed) $.ui.log(MODE === 'simple' ? summarySimple() : summary())
    return {}
  }).catch(async (_$: any, e: any, next: any) => next(e))   // fail OPEN: a broken pane never eats the command

  on('ui.close', { id: PANE }, async (_$: any, e: any, next: any) => {
    stopPoll()
    return next(e)
  }).catch(async (_$: any, e: any, next: any) => next(e))   // fail OPEN: the pane still closes

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($: any, e: any) => {
    if (kind === 'unread') {
      // Drawn before /pane ran (a reload while the pane stayed up): read, then redraw, and
      // poll from here on, as /pane would have. The pane is up, so /pane now closes it.
      reread($, true).then(() => $.ui.invalidate('ui.render'), () => $.ui.invalidate('ui.render'))
      open = true
      startPoll($)
    }
    paint(await ground($, e))
    return MODE === 'simple' ? drawSimple($, e, await nowMs($)) : draw($, e, await nowMs($))
  })
}

// ======================================================================== signal
// ONE SIDE OR THE OTHER, told apart by the working directory and nothing else:
//
//   · the PM side runs in a bundle root (`<cwd>/instance.config.json` exists). At
//     session.start it writes `loopd.pm.<bundle root>` = { sessionId, at } to the plugin
//     store, so a role agent of that bundle can find the session to tell. Newest wins,
//     except a session running as an agent (`$.session.info().agentType`, the tick
//     tick-spawn.sh starts with `--agent`), which writes nothing: the /loopd:dispatch
//     session keeps the key (dispatcher-in-code D12). A stale entry costs nothing, because
//     a send to a gone session is `isDelivered: false`.
//   · the role side runs in a linked worktree of a repo `link-repos.sh` marked. At every
//     turn.complete of the MAIN loop it resolves the bundle the way the plugin's
//     deny-destructive.sh guard does — `<cwd>/.git` is a FILE naming the gitdir, the gitdir's
//     `commondir` names the common dir, `<common>/loopd-bundle` names the bundle, and the
//     bundle must hold `instance.config.json` — writes `loopd.signal.<session id>` to the
//     store (the durable half, readable whether or not any message lands), and sends the PM
//     session ONE line. Every step that fails ends the hook silently: a main clone (`.git` a
//     directory), a repo with no marker, a marker naming nothing — each is "not a role
//     agent", the same absence-is-silence rule the deny hook keeps (docs/conventions.md §19).
//
// `turn.complete` is the end-of-work moment, not `session.end`: a `claude --bg` session stays
// alive and idle after its brief is answered and never fires session.end (measured
// 2026-10-09 on 2.1.293, docs/spikes/mods-in-background-sessions.md). A subagent's turn
// fires turn.complete too, with `agentId` set — an Explore child of a role agent is not the
// role agent finishing, so those are skipped. So is a turn Claude Code's own
// `[Cross-session delivery notice]` started: a PM session that HOLDS messages still answers
// the send `isDelivered: true` (queued, not read), the notice of the hold then starts a turn
// here, and a line for that turn would be held in its place — a loop with no end (#890).
//
// THE LINE ORDERS STEP 4 AND DECIDES NOTHING. Nothing here reads a task document, decides a
// status, submits a prompt or consumes a message: `check-dispatch.sh` is report-only because
// a checker that acted on its own reading would automate the loop's most expensive failure
// (plugin/seed/CONVENTIONS.md), and a signal that advanced a task would be that checker. The
// `session.receive` hook below passes every message through unchanged; it exists so the
// pass-through is stated and tested, not implied.
const GIT = '.git'
const COMMONDIR = 'commondir'
const MARKER = 'loopd-bundle'
const PM_KEY = 'loopd.pm.'
const SIGNAL_KEY = 'loopd.signal.'
const PREFIX = 'loopd-signal:'
// How Claude Code opens the prompt that says what became of an earlier send (held, expired,
// refused, dropped, released); measured on 2.1.346, where `turn.start` carries it as `text`.
const NOTICE = '[Cross-session delivery notice]'
// After this many undelivered sends in one session the role side stops sending and keeps
// writing the store: a session that is gone or refuses is not spammed, and step 4 still has
// the record. A held message is not one of these: it answers `isDelivered: true`.
const MAX_FAILED_SENDS = 2

// Module state. A reload starts it over; the store is the durable copy.
let turns = 0
let failedSends = 0
let noticeTurn = ''   // the id of the last main-loop turn a delivery notice started

// The one line the PM reads must stay one line: a path is a filename, and a filename may
// carry a newline or an ESC on this platform (docs/conventions.md §12). Control characters
// become one space; nothing else is touched.
function oneLine(s: string): string { return s.replace(/[\u0000-\u001f\u007f]+/g, ' ').trim() }
// The first line of a small file, trimmed — what `IFS= read -r` gives the deny hook.
function firstLine(v: unknown): string { return (raw(v).split('\n')[0] ?? '').replace(/\r$/, '').trim() }

// Lexical join + normalise: `base/rel` with `.` and `..` folded, no symlink resolved, so a
// relative `gitdir:` or `commondir` (git writes `../..`) lands on the path git means.
function join(base: string, rel: string): string {
  const p = rel.startsWith('/') ? rel : base.replace(/\/+$/, '') + '/' + rel
  const out: string[] = []
  for (const part of p.split('/')) {
    if (part === '' || part === '.') continue
    if (part === '..') { out.pop(); continue }
    out.push(part)
  }
  return '/' + out.join('/')
}

async function read($: any, path: string): Promise<string> {
  try { return firstLine(await $.fs.read(path)) } catch { return '' }
}

// The bundle a role agent's worktree belongs to, or '' — the deny hook's walk, read for read.
async function bundleOf($: any, cwd: string): Promise<string> {
  let st: any = null
  try { st = await $.fs.stat(cwd + '/' + GIT) } catch { st = null }
  if (!st || st.kind !== 'file') return ''          // a main clone, or no repo: not a role agent
  let gitdir = read_gitdir(await read($, cwd + '/' + GIT))
  if (!gitdir) return ''
  gitdir = join(cwd, gitdir)
  const common = await read($, gitdir + '/' + COMMONDIR)
  const commonDir = common ? join(gitdir, common) : gitdir
  const bundle = await read($, commonDir + '/' + MARKER)
  if (!bundle || !bundle.startsWith('/')) return ''
  const root = join('/', bundle)
  if (!(await exists($, root + '/' + CONFIG))) return ''   // a marker naming nothing: silence
  return root
}
function read_gitdir(line: string): string {
  if (!line.startsWith('gitdir:')) return ''
  return line.slice('gitdir:'.length).trim()
}

// Throws when the engine gives no usable record: an unknown session must not take the key.
async function agentType($: any): Promise<string> {
  const info = await $.session.info()
  if (!info || typeof info !== 'object') throw new Error('session.info gave no record')
  return raw(info.agentType)
}

// PM side, session.start: a session that starts in a bundle root, not as an agent, is that
// bundle's PM for as long as it is the newest one written. Anywhere else, or when the agent
// lookup fails, this does nothing. A throw is caught here and the event goes on.
async function signalStart($: any): Promise<void> {
  try {
    const cwd = await cwdOf($)
    if (cwd && await exists($, cwd + '/' + CONFIG) && !(await agentType($))) {
      const sid = await sessionId($)
      if (sid) await $.store.set(PM_KEY + cwd, { sessionId: sid, at: new Date().toISOString() })
    }
  } catch { /* fail open: the event goes on, nothing is recorded */ }
}

// Role side, turn.start: remember a turn that a delivery notice started. A notice delivered
// into a running turn raises no turn.start, so that turn still signals.
function signalTurnStart(e: any): void {
  if (e && !e.agentId && raw(e.text).startsWith(NOTICE)) noticeTurn = raw(e.turnId)
}

// Role side, turn.complete: the main loop's turn ended in a marked worktree ⇒ record it,
// then say so once. Every early return is "not a role agent" or "nothing to attribute".
async function signalTurn($: any, e: any): Promise<void> {
  try {
    if (e && typeof e.agentId === 'string' && e.agentId) return   // a subagent's turn
    if (noticeTurn && e && e.turnId === noticeTurn) return        // no work ended: record and count stay
    turns += 1
    const cwd = await cwdOf($)
    if (!cwd || await exists($, cwd + '/' + CONFIG)) return      // the PM, or no cwd
    const bundle = await bundleOf($, cwd)
    if (!bundle) return
    const sid = await sessionId($)
    if (!sid) return        // no id ⇒ no key ⇒ nothing anyone could attribute

    const reason = raw(e ? e.reason : '') || 'unknown'
    const record = {
      bundle, cwd, at: new Date().toISOString(), turns,
      durationMs: num(e ? e.durationMs : 0), reason,
      isAborted: !!(e && e.isAborted === true),
      delivered: null as boolean | null,
    }
    await $.store.set(SIGNAL_KEY + sid, record)       // the durable half, before any message

    if (failedSends >= MAX_FAILED_SENDS) return
    let pm: any = null
    try { pm = await $.store.get(PM_KEY + bundle) } catch { pm = null }
    const to = pm && typeof pm === 'object' ? raw(pm.sessionId) : ''
    if (!to || to === sid) return

    const text = oneLine(PREFIX + ' role session ' + sid + ' finished a turn in ' + cwd
      + ' (reason ' + reason + ', ' + record.durationMs + ' ms) — settle it first at step 4 of a /loopd:dispatch tick; this line orders the sweep and decides nothing')
    let delivered = false
    try {
      const sent = await $.session.send({ to: { sessionId: to }, text })
      delivered = !!(sent && sent.isDelivered === true)
    } catch { delivered = false }
    if (!delivered) failedSends += 1
    await $.store.set(SIGNAL_KEY + sid, { ...record, delivered })
  } catch { /* fail open: the event goes on; the store may hold the pre-send record */ }
}

function registerSignal(on: any) {
  // PM side, receive: a `loopd-signal:` line — and every other message — goes through to
  // Claude unchanged. Not consumed, no prompt submitted, no file touched: the tick decides.
  on('session.receive', async (_$: any, e: any, next: any) => {
    return next(e)
  }).catch(($: any, e: any, next: any) => next(e))
}

// ======================================================================== the switches
// Each mod is one boolean in the plugin's userConfig, read here and nowhere else — not a
// file, not the environment. Absent (an older /config, or a kit test passing none) is ON;
// only an explicit `false` turns one off, and an off mod registers no hook at all.
// An event may be hooked ONCE without a matcher, so the two events more than one mod wants —
// session.start and turn.complete — are hooked here and handed to each mod that is on, in a
// fixed order: usage (counts), pane (settles its held answers), signal (sends, last).
let USAGE = true
let PANE_ON = true
let SIGNAL = true

export function register(on: any, options?: any) {
  const o = options && typeof options === 'object' ? options : {}
  USAGE = o.usage !== false
  PANE_ON = o.pane !== false
  SIGNAL = o.signal !== false
  // paneMode is free text in /config: the manifest carries no `options` list, because Claude
  // Code 2.1.109 rejects the whole manifest over that key. So `simple` in any case, with any
  // surrounding space, is simple; anything else — a typo, empty, absent, not a string — is operator.
  MODE = typeof o.paneMode === 'string' && o.paneMode.trim().toLowerCase() === 'simple' ? 'simple' : 'operator'
  if (!USAGE && !PANE_ON && !SIGNAL) return   // the shell hooks alone: no module hook at all

  on('session.start', async ($: any, e: any, next: any) => {
    if (USAGE) usageStart($, e)
    if (PANE_ON) await paneStart($, e)
    if (SIGNAL) await signalStart($)
    return next(e)
  })
  on('turn.complete', async ($: any, e: any, next: any) => {
    if (USAGE) await usageTurn($, e)
    if (PANE_ON) await paneTurn($, e)
    if (SIGNAL) await signalTurn($, e)
    return next(e)
  })
  if (SIGNAL) {
    on('turn.start', async (_$: any, e: any, next: any) => {
      signalTurnStart(e)
      return next(e)
    })
  }
  if (USAGE) registerUsage(on)
  if (PANE_ON) registerPane(on)
  if (SIGNAL) registerSignal(on)
}
