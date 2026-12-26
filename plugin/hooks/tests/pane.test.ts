import { expect, mock, test } from 'claude-code/testing'

// Run from the plugin root: `claude plugin test`. No session, no sign-in, no network, no
// file: the files the mod reads are answered by stubs on fs.exists / fs.stat / fs.read / fs.list.
// Each test starts with the module freshly loaded, so `kind` is 'unread'. The usage and
// signal switches are OFF here (ONLY / SIMPLE), so the stubs below are every hook the pane
// mod reaches; switches.test.ts is where all three run together.

const ONLY = { options: { usage: false, signal: false } }
const CWD = '/work/_loopd-example'
const CONFIG = CWD + '/instance.config.json'
const SNAPSHOT = CWD + '/.loopd/SNAPSHOT.json'
const COUNTS = CWD + '/.loopd/counts.json'
const STAMPED = CWD + '/.loopd/seed-base/VERSION'
const METRICS = CWD + '/.loopd/METRICS.json'
const METRICS_LOCK = CWD + '/.loopd/.metrics-run/lock'
const METRICS_FAILED = CWD + '/.loopd/.metrics-run/failed'
const METRICS_SERVED = CWD + '/.loopd/.metrics-run/served'
const PANE_ID = 'loopd-board'

// What Claude Code passes a ui.render hook for this pane, apart from the surface.
const PANE = {
  plugin: 'loopd',
  component: 'Pane',
  requestId: PANE_ID,
  viewport: { columns: 140, rows: 40, isFullscreen: true },
  props: {
    title: 'loopd board',
    isFocused: true,
    bodyColumns: 100,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 30 },
    view: {},
  },
} as const

// A snapshot of the shape write-snapshot.sh emits (its header is the field list).
const SNAP = {
  _schema: 'loopd board snapshot v1',
  group: 'example',
  generated_at: '2026-10-08T01:02:03Z',
  counts: { projects: 2, tasks: 4, awaiting: 3 },
  projects: [
    {
      slug: 'alpha', title: 'Alpha project', description: 'never drawn', kind: 'build', status: 'active',
      autonomy: 'gated', owner: 'example-user-007', awaiting_close: false,
      phase_progress: { done: 1, total: 3 }, phases: [], deliverable_paths: [],
      tasks: [
        { id: 'task-001', title: 'Ship the widget', kind: 'build', status: 'in-progress', assignee: 'software-engineer',
          phase: '', in_flight: true, pr_mergeable: 'UNKNOWN', awaiting: '', open_questions: 0, open_question_ids: [],
          advisor_notes: 0, depends_on: [], prs: [{ repo: 'o/r', number: 7, url: 'https://github.com/o/r/pull/7' }] },
        { id: 'task-002', title: 'Decide the colour', kind: 'build', status: 'draft', assignee: '',
          phase: '', in_flight: false, pr_mergeable: 'UNKNOWN', awaiting: 'answer', open_questions: 2, open_question_ids: ['Q1', 'Q2'],
          advisor_notes: 0, depends_on: [], prs: [] },
        { id: 'task-003', title: 'Merge me', kind: 'build', status: 'in-review', assignee: 'software-engineer',
          phase: '', in_flight: false, pr_mergeable: 'MERGEABLE', awaiting: 'merge', open_questions: 0, open_question_ids: [],
          advisor_notes: 0, depends_on: [], prs: [{ repo: 'o/r', number: 8, url: 'https://github.com/o/r/pull/8' }] },
      ],
    },
    {
      slug: 'beta', title: 'Beta research', description: 'never drawn', kind: 'research', status: 'active',
      autonomy: 'gated', owner: '', awaiting_close: true,
      phase_progress: { done: 2, total: 2 }, phases: [], deliverable_paths: [],
      tasks: [
        { id: 'task-001', title: 'Done already', kind: 'research', status: 'done', assignee: 'cataloguer',
          phase: '', in_flight: false, pr_mergeable: 'UNKNOWN', awaiting: '', open_questions: 0, open_question_ids: [],
          advisor_notes: 0, depends_on: [], prs: [] },
      ],
    },
    // Listed out of display order: done, paused, active, empty active.
    { slug: 'epsilon', title: 'Epsilon shipped', status: 'done', awaiting_close: false, phase_progress: { done: 0, total: 0 },
      tasks: [{ id: 'task-001', title: 'Shipped', status: 'done', in_flight: false, awaiting: '', prs: [] }] },
    { slug: 'delta', title: 'Delta on hold', status: 'paused', awaiting_close: false, phase_progress: { done: 0, total: 0 },
      tasks: [{ id: 'task-001', title: 'Waiting', status: 'draft', in_flight: false, awaiting: '', prs: [] }] },
    { slug: 'gamma', title: 'Gamma steady', status: 'active', awaiting_close: false, phase_progress: { done: 0, total: 0 },
      tasks: ['done', 'done', 'cancelled', 'in-progress'].map((status, i) => ({ id: 'task-00' + (i + 1), title: 'G' + i, status, in_flight: false, awaiting: '', prs: [] })) },
    { slug: 'zeta', title: 'Zeta empty', status: 'active', awaiting_close: false, phase_progress: { done: 0, total: 0 }, tasks: [] },
  ],
}
const GENERATED = Date.parse(SNAP.generated_at)
// 45 columns of content inside the operator pane's 2-column padding on either side.
const NARROW = { ...PANE, props: { ...PANE.props, bodyColumns: 49 } }

type World = {
  files: Map<string, { text: string; mtimeMs: number }>
  logged: string[]
  submitted: unknown[]
  prompted: unknown[]
  reads: number
  readOf?: string[]
  statOf?: string[]
  opened: number
  closed: number
  registered: string[]
  onRun?: (e: any) => void
  failReads?: Set<string>
  root?: string
  cwd?: string
}

// Every stub the mod's hooks can reach, registered before the first call on `$`.
// `placed` is what the surface answers $.ui.open with: false is a terminal too narrow.
// `hold` makes the dispatch run stay in flight until the test lets it go (a mock-clock sleep).
function stubs(on: any, w: World, placed = true, hold?: () => Promise<void>) {
  on('session.start', () => ({ cwd: CWD }))
  on('command.register', (_$: any, e: any) => { w.registered.push(e.name); return { value: undefined } })
  on('session.cwd', () => ({ value: w.cwd ?? CWD }))
  on('session.root', () => ({ value: w.root ?? CWD }))
  on('ui.log', (_$: any, e: any) => { w.logged.push(e.text); return { value: undefined } })
  on('ui.open', () => { w.opened += 1; return { value: placed ? { isPlaced: true } : { isPlaced: false, reason: 'the terminal is 80 columns' } } })
  on('ui.close', () => { w.closed += 1; return { value: undefined } })
  // Answer questions runs its COMMAND through the engine (prompt.submit refuses a text that
  // begins with `/`); the stub records what reached it. The prompt.submit stub stays so a
  // regression back to a prompt is counted too (asserted zero).
  on('command.run', async (_$: any, e: any) => { w.submitted.push(e); if (hold) await hold(); if (w.onRun) w.onRun(e); return {} })
  on('turn.complete', () => ({ text: '' }))
  on('prompt.submit', (_$: any, e: any) => { w.prompted.push(e); return { text: e.text } })
  on('fs.exists', (_$: any, e: any) => ({ value: w.files.has(e.path) }))
  on('fs.stat', (_$: any, e: any) => {
    const f = w.files.get(e.path)
    if (w.statOf) w.statOf.push(e.path)
    return f ? { value: { kind: 'file', size: f.text.length, mtimeMs: f.mtimeMs, isLink: false } } : { deny: 'ENOENT' }
  })
  on('fs.list', (_$: any, e: any) => {
    const dir = e.path.replace(/\/+$/, '') + '/'
    const out = new Map<string, any>()
    for (const [path, f] of w.files) {
      if (!path.startsWith(dir)) continue
      const rest = path.slice(dir.length), slash = rest.indexOf('/')
      const name = slash < 0 ? rest : rest.slice(0, slash)
      out.set(name, slash < 0 ? { name, kind: 'file', size: f.text.length, mtimeMs: f.mtimeMs, isLink: false } : { name, kind: 'dir', size: 0, mtimeMs: 0, isLink: false })
    }
    return out.size ? { value: [...out.values()] } : { deny: 'ENOENT' }
  })
  on('fs.read', (_$: any, e: any) => {
    const f = w.files.get(e.path)
    w.reads += 1
    if (w.readOf) w.readOf.push(e.path)
    if (w.failReads && w.failReads.delete(e.path)) return { deny: 'EACCES' }
    return f ? { value: f.text } : { deny: 'ENOENT' }
  })
}

// The counts.json status-line.sh would write beside a snapshot (counts.sh is its one
// definition): the in-progress task of alpha has a working session, one more is idle.
function countsOf(snap: any): unknown {
  if (!snap || typeof snap !== 'object' || !Array.isArray(snap.projects)) return null
  const tasks = snap.projects.flatMap((p: any) => p.tasks || [])
  const verbs = ['approve', 'answer', 'merge', 'unblock']
  return {
    in_progress: tasks.filter((t: any) => t.status === 'in-progress').length,
    in_review: tasks.filter((t: any) => t.status === 'in-review').length,
    sessions: { working: 1, idle: 1, dead: 0 },
    need_you: tasks.filter((t: any) => verbs.includes(t.awaiting)).length + snap.projects.filter((p: any) => p.awaiting_close).length,
    queue: 'on', task_sessions: { 'projects/alpha/tasks/task-001.md': 'working' }, written_at: snap.generated_at,
  }
}

function world(snapshot: unknown | null, withConfig = true, counts: unknown = countsOf(snapshot)): World {
  const files = new Map<string, { text: string; mtimeMs: number }>()
  if (withConfig) files.set(CONFIG, { text: '{"org": "fixture-org"}', mtimeMs: 1 })
  if (withConfig) files.set(STAMPED, { text: '4.11.0\n', mtimeMs: 1 })
  if (snapshot !== null) files.set(SNAPSHOT, { text: typeof snapshot === 'string' ? snapshot : JSON.stringify(snapshot), mtimeMs: 1000 })
  if (counts !== null) files.set(COUNTS, { text: typeof counts === 'string' ? counts : JSON.stringify(counts), mtimeMs: 500 })
  return { files, logged: [], submitted: [], prompted: [], reads: 0, opened: 0, closed: 0, registered: [] }
}

async function open($: any) {
  await $.session.start({ surface: 'terminal', isInteractive: true, cwd: CWD })
  const out = await $.command.run({ command: 'pane', args: '' })
  return out
}
const pane = ($: any, args = '') => $.command.run({ command: 'pane', args })

// Every string the drawing shows, joined — the assertions below read the WHOLE pane so a
// line that must be absent (question text, a description) is asserted absent everywhere.
async function shown(ui: any): Promise<string> {
  const all = await ui.findAll({ type: 'Text' })
  return all.map((el: any) => el.text).join('\n')
}
// The pane's rows as drawn: each top-level Text, and each row Box holding a copy Button
// (never the operator buttons' Box), its coloured segments joined.
function flat(n: any): string { return typeof n === 'string' ? n : n && n.children ? n.children.map(flat).join('') : '' }
async function rowsOf(ui: any): Promise<string[]> {
  return (await ui.drawn()).children.filter((c: any) => c.type === 'Text' || (c.type === 'Box' && c.props.key !== 'buttons' && c.props.key !== 'views')).map(flat)
}
const cols = (s: string) => Array.from(s).length
const AWAITING_MD = CWD + '/.loopd/AWAITING.md'
const AWAITING_JSON = CWD + '/.loopd/AWAITING.json'
const ROWS_HINT = '   /loopd:whats-up prints the rows'
const NEVER = 'Dispatch: never started · /loopd:dispatch'
// The banner's mark, the brand line cut to the width beside row 2, the rule to the edge beside row 3.
const LOGO = ['   ▄▄▄▄', '◀━▐    ▌', '  ▝▄▄▄▄▘'] as const
function header(w: number, brand = 'loopd v4.11.0 · example · org: fixture-org'): string[] {
  const room = w - 9
  return [LOGO[0], LOGO[1] + ' ' + (cols(brand) <= room ? brand : Array.from(brand).slice(0, room - 1).join('') + '…'), LOGO[2] + ' ' + '─'.repeat(room)]
}

test('/pane draws the approved layout at 45 columns: header, PROJECTS, IN PROGRESS, IN REVIEW, NEEDS YOU, buttons', ONLY, async ($, on) => {
  const w = world(SNAP)
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', rendered: 'ℹ️ **Needs you:**\n- #1 ❓ **answer** — Colour · Recommend: y `ans 1`\n' }), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })

  const out = await open($)
  expect(out).toEqual({})
  expect(w.opened).toBe(1)
  expect(w.logged).toEqual([])      // placed, so no transcript fallback line

  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(rows).toEqual([
    ...header(45),
    ' '.repeat(36) + '3 min ago',     // the age alone: the count is NEEDS YOU's
    ' ',
    'PROJECTS (6)',
    ' ',
    '● alpha' + ' '.repeat(18) + '2 need you · running',   // alpha/task-001 is working in countsOf()
    '  ░░░░░░░░░░  0/3  phases 1/3',
    ' ',
    '✓ beta' + ' '.repeat(35) + 'done',  // awaiting_close: done, and the close is not counted here
    '  ██████████  1/1  phases 2/2',
    ' ',
    '● gamma',
    '  ██████░░░░  2/3',               // cancelled is not counted; floor(10*2/3) = 6 cells
    ' ',
    '● zeta',                          // no tasks: no bar
    ' ',
    '○ delta' + ' '.repeat(32) + 'paused',
    ' ',
    '✓ epsilon' + ' '.repeat(30) + 'closed',
    ' ',
    ' ',
    'IN PROGRESS (2)',
    ' ',
    '   1 working · 1 idle · 0 dead',
    ' ',
    '   software-engineer  Ship the' + ' '.repeat(8) + 'working', ' '.repeat(22) + 'widget',
    '   unassigned  G3' + ' '.repeat(27) + '—',
    ' ',
    ' ',
    'IN REVIEW (1)',
    ' ',
    '   software-engineer  Merge me',
    ' ',
    ' ',
    'NEEDS YOU (3)',
    ' ',
    '#1 ❓ answer Colour',
    '   Recommend: y  ans 1',
    ' ',
    '─'.repeat(45),
    ' ',
    NEVER,
    ' ',                               // the buttons' Box sits between these two
  ])
  for (const r of rows) expect(cols(r)).toBeLessThanOrEqual(45)
  const text = await shown(ui)
  // No zero counts, no project titles, no ISO timestamp.
  expect(text).not.toMatch(/\b0 need you|approve 0|phases 0\/0|PROJECTS \(0\)/)
  for (const title of ['Alpha project', 'Beta research', 'Gamma steady', 'Zeta empty', 'Delta on hold', 'Epsilon shipped']) expect(text).not.toContain(title)
  expect(text).not.toContain('2026-10-08')
  // The allowlist, from the other side: nothing the snapshot carries that the board must
  // not show is drawn — and the description/owner fields are not drawn either.
  expect(text).not.toContain('never drawn')
  expect(text).not.toContain('example-user-007')
  expect(text).not.toContain('Q1')
  // One plain copy Button per PROJECTS name, keyed by row index and with
  // no hotkey or autofocus; then the three operator buttons, in order, and no Tick.
  const buttons = await ui.findAll({ type: 'Button' })
  expect(buttons.map((b: any) => [b.key, b.props.label, b.props.hotkey, b.props.plain, b.props.autoFocus])).toEqual([
    ['view-projects', 'Projects', undefined, true, undefined], ['view-metrics', 'Metrics', undefined, true, undefined],
    ...['alpha', 'beta', 'gamma', 'zeta', 'delta', 'epsilon'].map((s, i) => ['copy-project-' + i, s, undefined, true, undefined]),
    ['copy-need-1', 'ans 1', undefined, true, undefined],
    ['answer', '✎ Answer Questions', undefined, true, undefined], ['refresh', '↻ Refresh', undefined, true, undefined],
    ['close', '✕ Close Pane', undefined, true, undefined]])
  // No hotkey on any button, so the kit draws no `a:`/`r:`/`c:` hint.
  expect(text).not.toMatch(/\b[arc]:/)
  // A blank line, a rule of the pane's width, a blank line and the dispatch footer above the buttons; one blank line under them.
  const drawn = ((await ui.drawn()) as any).children
  const at = drawn.findIndex((c: any) => c.type === 'Box' && c.props.key === 'buttons')
  expect(drawn.slice(at - 4, at).map(flat).concat(drawn.slice(at + 1).map(flat))).toEqual([' ', '─'.repeat(45), ' ', NEVER, ' '])
  // The pane is padded 2 columns either side; the operator row adds no padding of its own.
  const root = ((await ui.drawn()) as any).props
  expect([root.paddingLeft, root.paddingRight]).toEqual([2, 2])
  const row = drawn[at]
  expect([row.props.paddingLeft, row.props.flexDirection, row.props.columnGap]).toEqual([undefined, 'row', 2])
  expect(text).not.toMatch(/tick/i)
  await ui.unmount()
})

test('the layout is coloured with the pastel palette; the buttons take the muted three', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const segs = (await ui.findAll({ type: 'Text' })).filter((el: any) => el.props.color !== undefined)
  const colour = (t: string) => segs.filter((el: any) => el.text === t).map((el: any) => el.props.color)
  // The mark in the banner's own two: pink gate and arrow, blue tube; the brand line bold in the theme's text.
  expect([colour('▄'), colour('◀━')]).toEqual([['#ff7ac2'], ['#ff7ac2']])
  expect([colour('▄▄▄'), colour('▐    ▌'), colour('▝▄▄▄▄▘')]).toEqual([['#5ea2ff'], ['#5ea2ff'], ['#5ea2ff']])
  const brandSeg = segs.find((el: any) => el.text.startsWith('loopd v4.11.0'))
  expect([brandSeg?.props.color, brandSeg?.props.bold]).toEqual(['text', true])
  expect(colour('3 min ago')).toEqual(['#6c7488'])
  expect(colour('─'.repeat(36))).toEqual(['#33658A'])              // beside the mark's row 3
  expect(colour('─'.repeat(45))).toEqual(['#33658A'])              // above the buttons
  expect(colour('3 need you')).toEqual([])                 // no header count
  expect(colour('NEEDS YOU')).toEqual(['#DA627D'])
  expect(colour(' (3)')).toEqual(['#DA627D'])
  expect(colour('alpha')).toEqual(['text'])             // a PROJECTS name inside its copy Button
  expect(colour('epsilon')).toEqual(['#6c7488'])
  expect(colour('2 need you')).toEqual(['#DA627D'])
  expect(colour('IN PROGRESS')).toEqual(['#86BBD8'])
  expect(colour('IN REVIEW')).toEqual(['#86BBD8'])
  expect(colour('working')).toEqual(['#86BBD8'])          // alpha's row: a session is working
  expect(colour('—')).toEqual(['#6c7488'])                // gamma's row: none recorded
  expect(colour('0 dead')).toEqual(['#DA627D'])
  expect(colour('PROJECTS')).toEqual(['#FCA17D'])
  expect(colour('● ')).toEqual(['#86BBD8', '#86BBD8', '#86BBD8'])
  expect(colour('██████')).toEqual(['#06969A'])
  expect(colour('░░░░')).toEqual(['#33658A'])
  expect(colour('2/3')).toEqual([])                       // inside '  2/3', grey
  expect(colour('  2/3')).toEqual(['#6c7488'])
  expect(colour('○ ')).toEqual(['#6c7488'])
  expect(colour('paused')).toEqual(['#6c7488'])
  expect(colour('✓ ')).toEqual(['#76d6a4', '#6c7488'])    // beta awaits its close; epsilon is closed
  expect(colour('done')).toEqual(['#76d6a4'])
  expect(colour('closed')).toEqual(['#6c7488'])
  expect([...new Set(segs.map((el: any) => el.props.color))].sort()).toEqual(['#06969A', '#33658A', '#5ea2ff', '#6c7488', '#76d6a4', '#86BBD8', '#9A348E', '#DA627D', '#FCA17D', '#ff7ac2', 'text'])
  // The kit's Button drops a colour prop, so each operator button's label is a coloured Text
  // child: teal, deep blue, plum — never the bright rose or peach.
  const row = ((await ui.drawn()) as any).children.find((c: any) => c.type === 'Box' && c.props.key === 'buttons')
  const tone = row.children.map((b: any) => [b.props.key, b.props.color, b.children.map((t: any) => [flat(t), t.props.color])])
  expect(tone).toEqual([
    ['answer', undefined, [['✎ Answer Questions', '#06969A']]],
    ['refresh', undefined, [['↻ Refresh', '#33658A']]],
    ['close', undefined, [['✕ Close Pane', '#9A348E']]]])
  await ui.unmount()
})

test('HEADER AGE: counts.json with no written_at, so the age reads off the snapshot, and the poll redraws it as it changes', ONLY, async ($, on) => {
  const { written_at: _, ...noStamp } = countsOf(SNAP) as any
  const w = world(SNAP, true, noStamp)
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED + 59 * 1000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const head = async () => (await rowsOf(ui))[3] ?? ''
  expect(await head()).toMatch(/just now$/)
  expect(cols(await head())).toBe(45)
  // No snapshot write, so no mtime change: only the age moved, and the poll redraws it.
  await clock.advance(5000)
  expect(await head()).toMatch(/ 1 min ago$/)
  expect(w.reads).toBe(4)   // the snapshot, counts.json, the config and the stamped VERSION, once each
  const cases: [string, string][] = [
    [new Date(GENERATED + 64000 - 59 * 60000).toISOString(), '59 min ago'],
    [new Date(GENERATED + 64000 - 47 * 3600000).toISOString(), '47 h ago'],
    [new Date(GENERATED + 64000 - 48 * 3600000).toISOString(), '2 d ago'],
    [new Date(GENERATED + 64000 + 60000).toISOString(), 'age unknown'],   // in the future
    ['yesterday', 'age unknown'],
    ['', 'age unknown'],
  ]
  let m = 2000
  for (const [at, want] of cases) {
    w.files.set(SNAPSHOT, { text: JSON.stringify({ ...SNAP, generated_at: at }), mtimeMs: m++ })
    await ui.press({ key: 'refresh' })
    expect(await head()).toMatch(new RegExp(' ' + want + '$'))
  }
  await ui.unmount()
})

test('HEADER LOGO: the banner mark, the brand line cut to the width, the rule to the edge, then the age alone', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  let ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  let rows = await rowsOf(ui)
  expect(rows.slice(0, 5)).toEqual([LOGO[0], LOGO[1] + ' loopd v4.11.0 · example · org: fixt…', LOGO[2] + ' ' + '─'.repeat(36), ' '.repeat(36) + '3 min ago', ' '])
  for (const r of rows.slice(1, 4)) expect(cols(r)).toBe(45)
  await ui.unmount()
  ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  rows = await rowsOf(ui)
  expect(rows[1]).toBe(LOGO[1] + ' loopd v4.11.0 · example · org: fixture-org')   // fits in 96: not cut
  expect(rows[2]).toBe(LOGO[2] + ' ' + '─'.repeat(87))
  // No stamped VERSION, a junk one, no org: each part is left out, never guessed.
  w.files.delete(STAMPED)
  w.files.set(CONFIG, { text: '{}', mtimeMs: 2 })
  await ui.press({ key: 'refresh' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd · example')
  w.files.set(STAMPED, { text: '4.11\u001b[2J\n', mtimeMs: 3 })
  await ui.press({ key: 'refresh' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd · example')
  await ui.unmount()
})

test('HEADER VERSION: loopd v<plugin_version> from counts.json, else v<stamp>, else bare; group and org go whole when the room is short', ONLY, async ($, on) => {
  const withPlugin = (v: unknown, m: number) => ({ text: JSON.stringify({ ...(countsOf(SNAP) as any), plugin_version: v }), mtimeMs: m })
  const w = world(SNAP)
  w.files.set(COUNTS, withPlugin('4.12.1', 600))
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  let ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd v4.12.1 · example · org: fixture-org')
  await ui.unmount()
  ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: 0 }, surface: 'terminal' })
  expect((await rowsOf(ui)).slice(0, 3)).toEqual(header(41, 'loopd v4.12.1 · example · org: fixture-org'))
  await ui.unmount()
  // 17 columns beside the mark leave 4 after the name: group and org go whole; 18 leave 5 and the group is cut.
  ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: 30 }, surface: 'terminal' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd v4.12.1')
  await ui.unmount()
  ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: 31 }, surface: 'terminal' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd v4.12.1 · e…')
  await ui.unmount()
  ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  // An older status line writes no plugin_version, and a junk one is not a version: the stamp, as before.
  w.files.set(COUNTS, { text: JSON.stringify(countsOf(SNAP)), mtimeMs: 700 })
  await ui.press({ key: 'refresh' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd v4.11.0 · example · org: fixture-org')
  for (const junk of ['4.12', '4.12.1\u001b[2J', 4.12, null]) {
    w.files.set(COUNTS, withPlugin(junk, 800))
    await ui.press({ key: 'refresh' })
    expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd v4.11.0 · example · org: fixture-org')
  }
  // No stamp: the plugin version alone; neither: no version at all.
  w.files.delete(STAMPED)
  w.files.set(COUNTS, withPlugin('4.12.1', 900))
  await ui.press({ key: 'refresh' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd v4.12.1 · example · org: fixture-org')
  w.files.set(COUNTS, { text: JSON.stringify(countsOf(SNAP)), mtimeMs: 1000 })
  await ui.press({ key: 'refresh' })
  expect((await rowsOf(ui))[1]).toBe(LOGO[1] + ' loopd · example · org: fixture-org')
  await ui.unmount()
})

test('HEADER AGE: a fresh counts.json written_at wins over an old snapshot; an invalid one falls back to the snapshot', ONLY, async ($, on) => {
  const now = GENERATED + 2 * 3600000
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, written_at: new Date(now - 30000).toISOString() })
  stubs(on, w)
  mock.clock(on, { now })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  expect((await rowsOf(ui))[3]).toMatch(/ just now$/)
  w.files.set(COUNTS, { text: JSON.stringify({ ...FIXTURE_COUNTS, written_at: 'yesterday' }), mtimeMs: 900 })
  await ui.press({ key: 'refresh' })
  expect((await rowsOf(ui))[3]).toMatch(/ 2 h ago$/)
  await ui.unmount()
})

test('width comes from bodyColumns, 45 when absent or 0; a 120-emoji slug is cut by code point and its count is not', ONLY, async ($, on) => {
  const snap = JSON.parse(JSON.stringify(SNAP))
  snap.projects[0].slug = 'a' + '😀'.repeat(119)
  const w = world(snap)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  // The content width: bodyColumns less the 2-column padding either side.
  for (const [props, width] of [[{ bodyColumns: 0 }, 41], [{ bodyColumns: undefined }, 41], [{ bodyColumns: 60 }, 56]] as [{ bodyColumns?: number }, number][]) {
    const ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, ...props }, surface: 'terminal' })
    const rows = await rowsOf(ui)
    expect(rows.slice(0, 3)).toEqual(header(width))
    for (const r of rows) expect(cols(r)).toBeLessThanOrEqual(width)
    const alpha = rows.find(r => r.startsWith('● a'))!
    expect(cols(alpha)).toBe(width)
    expect(alpha).toMatch(/…  *2 need you$/)
    for (const r of rows) expect(r).not.toMatch(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/)   // no half a pair
    await ui.unmount()
  }
})

test('PADDING: every row, the buttons and the info line start at column 2 and end by bodyColumns - 2', ONLY, async ($, on) => {
  const w = world(SNAP, true, null)   // no counts.json, so the info line is drawn as well
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  for (const body of [45, 49, 60, 100]) {
    const ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: body }, surface: 'terminal' })
    const root: any = await ui.drawn()
    const left = root.props.paddingLeft
    expect(left).toBeGreaterThanOrEqual(2)
    expect(root.children.at(-1).children.map(flat)).toEqual([HINT])
    for (const c of root.children) {
      const width = c.type === 'Box' && c.props.key === 'buttons'
        ? c.children.reduce((n: number, b: any) => n + cols(flat(b)), 0) + c.props.columnGap * (c.children.length - 1)
        : cols(flat(c))
      expect(left + width).toBeLessThanOrEqual(body - 2)
    }
    await ui.unmount()
  }
})

test('/pane toggles: open, /pane closes through $.ui.close and stops the poll, /pane close on a closed pane does nothing', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  expect([w.opened, w.closed]).toEqual([1, 0])
  await pane($)
  expect([w.opened, w.closed]).toEqual([1, 1])
  // The ui.close hook ran, so the poll is gone: a moved snapshot is not read.
  w.files.set(SNAPSHOT, { text: JSON.stringify(SNAP), mtimeMs: 2000 })
  await clock.advance(5000)
  expect(w.reads).toBe(4)   // the open's four reads: the snapshot, counts.json, the config, the stamped VERSION
  await pane($, 'close')
  expect([w.opened, w.closed]).toEqual([1, 1])
  await pane($)
  expect([w.opened, w.closed]).toEqual([2, 1])
  await pane($, ' close ')
  expect([w.opened, w.closed]).toEqual([2, 2])
  expect(w.logged).toEqual([])
})

test('/pane after an unplaced open opens again rather than closing', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w, false)
  mock.clock(on)
  await open($)
  await pane($)
  expect([w.opened, w.closed]).toEqual([2, 0])
})

test('outside a loopd bundle the pane says so and draws nothing else', ONLY, async ($, on) => {
  const w = world(SNAP, false)   // a snapshot, but no instance.config.json: not a bundle
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).toContain('not a loopd bundle')
  expect(text).not.toContain('awaiting you')
  expect(text).not.toContain('need you')
  // Never read the snapshot when the cwd is not a bundle: no walk up, no second path.
  expect(w.reads).toBe(0)
  await ui.unmount()
})

// A Bash `cd` moves the session's cwd but not the directory it started in (2026-11-11).
test('started in the bundle, cd-ed elsewhere: the pane still draws the bundle', ONLY, async ($, on) => {
  const w = world(SNAP)
  w.cwd = '/work/loopd'
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).not.toContain('not a loopd bundle')
  expect(text).toContain('PROJECTS')
  await ui.unmount()
})

test('started outside a bundle, cd-ed into one: the pane draws the cwd bundle', ONLY, async ($, on) => {
  const w = world(SNAP)
  w.root = '/work/loopd'
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).not.toContain('not a loopd bundle')
  expect(text).toContain('PROJECTS')
  await ui.unmount()
})

test('neither the start directory nor the cwd is a bundle: the message names the cwd', ONLY, async ($, on) => {
  const w = world(SNAP, false)
  w.root = '/work/elsewhere'
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).toContain('not a loopd bundle — no instance.config.json in ' + CWD)
  expect(w.reads).toBe(0)
  await ui.unmount()
})

test('no snapshot: the one off-switch line, with the touch that turns it on', ONLY, async ($, on) => {
  const w = world(null)
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).toContain('board OFF')
  expect(text).toContain('touch .loopd/SNAPSHOT.json')
  expect(text).not.toContain('need you')
  expect(w.reads).toBe(0)
  await ui.unmount()
})

test('malformed JSON is one error line and no throw; wrong types draw as 0', ONLY, async ($, on) => {
  const w = world('{ this is not json')
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  let text = await shown(ui)
  expect(text).toContain('not valid JSON')
  expect(text).not.toContain('need you')

  // Valid JSON, wrong types (conventions 11d): every number goes through toint().
  w.files.set(SNAPSHOT, { text: JSON.stringify({ counts: { projects: 'many', tasks: null, awaiting: -3 }, projects: 'nope', group: 7 }), mtimeMs: 2000 })
  await ui.press({ key: 'refresh' })
  text = await shown(ui)
  expect(await rowsOf(ui)).toEqual([...header(96, 'loopd v4.11.0 · org: fixture-org'), ' '.repeat(85) + 'age unknown', ' ', 'PROJECTS', ' ', ' ',
    'IN PROGRESS (?)', ' ', '   ? working · ? idle · ? dead', ' ', '   nothing right now', ' ', ' ', 'IN REVIEW (?)', ' ', '   none', ' ', ' ',
    'NEEDS YOU (?)', ' ', ROWS_HINT, ' ', '─'.repeat(96), ' ', NEVER, ' ', 'refresh: the queue is off'])
  await ui.unmount()
})

test('a title carrying a newline, a tab, ESC and a bidi override is drawn without them, and a number is never clipped', ONLY, async ($, on) => {
  const snap = JSON.parse(JSON.stringify(SNAP))
  snap.projects[0].tasks[0].title = 'Ship\nthe\u001b[2Jwidget\u202e now\tplease'
  snap.projects[0].slug = 'alpha\u0000project'
  snap.projects[0].phase_progress = { done: 1234567890, total: '1234567891' }
  const w = world(snap)
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  // The terminal sink's rule, matched exactly: every category-C code point is dropped and
  // the whitespace controls become one space \u2014 so the newline is a space, the tab is a
  // space, ESC and the bidi override are gone, and the `[2J` that followed ESC arrives as
  // inert text (its own docstring says so). A CSI stripper would be a blocklist of known
  // sequences, which conventions 11 rejects; a terminal acts on none of this without ESC.
  expect(text).toContain('Ship the[2Jwidget now please')
  expect(text).toContain('alphaproject')
  expect(text).not.toContain('\u001b')
  expect(text).not.toContain('\u202e')
  expect((await rowsOf(ui)).filter(r => r.startsWith('   software-engineer  Ship the[2Jwidget now please '))).toHaveLength(1)   // one row, not a forged second
  expect(text).toContain('phases 1234567890/1234567891')
  await ui.unmount()
})

test('Answer questions runs exactly /loopd:answer, once per press, never as a prompt', ONLY, async ($, on) => {
  const w = world(SNAP)
  const clock = mock.clock(on)
  // The real engine queues a plugin's command run until the session is idle; the stub
  // stands in for that wait by sleeping on the mock clock until the test advances it.
  stubs(on, w, true, () => clock.sleep(1000))
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'answer' })
  // A refused run is drawn, so a failure here shows the engine's reason in the dump.
  expect(await shown(ui)).not.toContain('answer refused')
  expect(w.submitted.length).toBe(1)
  expect(w.submitted[0]).toMatchObject({ command: 'loopd:answer' })
  expect((w.submitted[0] as any).args ?? '').toBe('')
  expect(w.prompted).toEqual([])            // never as a prompt: the engine refuses a `/` text there
  expect(await shown(ui)).toContain('answer queued')
  // A second press while the first is still in flight is one run, not two.
  await ui.press({ key: 'answer' })
  expect(w.submitted.length).toBe(1)
  // Once the run has gone through, the footer clears and the next press is a new run.
  await clock.advance(1000)
  expect(await shown(ui)).not.toContain('answer queued')
  await ui.press({ key: 'answer' })
  expect(w.submitted.length).toBe(2)
  await ui.unmount()
})

test('a refused Answer run is drawn in the footer, not swallowed', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  mock.clock(on)
  w.onRun = () => { throw new Error('busy') }
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'answer' })
  expect(await shown(ui)).toContain('answer refused: ')
  expect(await shown(ui)).not.toContain('answer queued')
  await ui.unmount()
})

test('Close pane closes through $.ui.close, the way /pane close does, and the poll stops', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'close' })
  expect([w.opened, w.closed]).toEqual([1, 1])
  expect(w.submitted).toEqual([])
  w.files.set(SNAPSHOT, { text: JSON.stringify(SNAP), mtimeMs: 2000 })
  await clock.advance(5000)
  expect(w.reads).toBe(4)   // the open's four reads: the snapshot, counts.json, the config, the stamped VERSION
  // Closed, so the next /pane opens again rather than closing.
  await pane($)
  expect([w.opened, w.closed]).toEqual([2, 1])
})

// What reached $.ui.copy, and what the stub answers it with.
function copies(on: any, answer: (e: any) => any = () => ({ value: { isCopied: true } })) {
  const got: any[] = []
  on('ui.copy', (_$: any, e: any) => { got.push({ text: e.text, surface: e.surface }); return answer(e) })
  return got
}
const footer = async (ui: any) => (await shown(ui)).split('\n').filter(l => /^(copied|copy |answer )/.test(l))

test('COPY FROM PROJECTS: a name copies its slug, with the same footer line', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const got = copies(on)
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await ui.press({ key: 'copy-project-3' })
  expect(got).toEqual([{ text: 'zeta', surface: 'terminal' }])
  expect(await footer(ui)).toEqual(['copied: zeta'])
  await ui.unmount()
})

const UPDATE_LINE = 'Update available! Run: /loopd:update, then /reload-plugins'
const versions = (plugin: unknown, latest: unknown, m = 600) =>
  ({ text: JSON.stringify({ ...(countsOf(SNAP) as any), plugin_version: plugin, latest_version: latest }), mtimeMs: m })

test('UPDATE LINE: a newer latest_version draws one pink line last, the commands bold; equal, older, missing or junk draws none', ONLY, async ($, on) => {
  const w = world(SNAP)
  w.files.set(COUNTS, versions('4.12.1', '4.12.3'))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  let rows = await rowsOf(ui)
  expect(rows.slice(-2)).toEqual([' ', UPDATE_LINE])                 // directly under the buttons' blank line
  const last = ((await ui.drawn()) as any).children.at(-1)
  expect(last.children.map((t: any) => [flat(t), t.props.color, t.props.bold])).toEqual([
    ['Update available! Run: ', '#ff7ac2', undefined], ['/loopd:update', '#ff7ac2', true],
    [', then ', '#ff7ac2', undefined], ['/reload-plugins', '#ff7ac2', true]])
  // Numeric per field: 4.10.0 is newer than 4.9.0.
  w.files.set(COUNTS, versions('4.9.0', '4.10.0', 700))
  await ui.press({ key: 'refresh' })
  expect((await rowsOf(ui)).at(-1)).toBe(UPDATE_LINE)
  let m = 800
  for (const [plugin, latest] of [['4.12.3', '4.12.3'], ['4.12.3', '4.12.1'], ['4.10.0', '4.9.0'], ['4.12.1', undefined], [undefined, '4.12.3'], ['4.12.1', '4.13'], ['4.12.1', '4.13.0\u001b[2J']]) {
    w.files.set(COUNTS, versions(plugin, latest, m++))
    await ui.press({ key: 'refresh' })
    rows = await rowsOf(ui)
    expect(rows.at(-1)).toBe('refresh: the queue is off')
    expect(rows.join('\n')).not.toContain('Update available')
  }
  await ui.unmount()
})

test('UPDATE LINE: below a transient note, and wrapped between the two commands at narrow widths, never inside one', ONLY, async ($, on) => {
  const w = world(SNAP)
  w.files.set(COUNTS, versions('4.12.1', '4.12.3'))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  copies(on)
  await open($)
  let ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'copy-project-3' })
  expect((await rowsOf(ui)).slice(-3)).toEqual([' ', 'copied: zeta', UPDATE_LINE])
  await ui.unmount()
  for (const [body, want] of [
    [66, [UPDATE_LINE]],
    [49, ['Update available! Run: /loopd:update,', 'then /reload-plugins']],
    [0, ['Update available! Run: /loopd:update,', 'then /reload-plugins']],
    [30, ['Update available! Run:', '/loopd:update,', 'then /reload-plugins']],
  ] as const) {
    ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: body }, surface: 'terminal' })
    const rows = await rowsOf(ui)
    expect(rows.slice(-want.length - 1)).toEqual(['copied: zeta', ...want])
    await ui.unmount()
  }
})

test('SHAPE GUARD: an empty slug or id, or one with /, .. or whitespace, is never copied; keys stay unique', ONLY, async ($, on) => {
  const bad = ['', 'a/b', '..', 'a..b', 'a b', ' alpha', 'alpha\n']
  const snap = { ...SNAP, projects: [
    ...bad.map(slug => ({ slug, status: 'active', awaiting_close: true, tasks: [] })),
    { slug: 'alpha', status: 'active', awaiting_close: false, tasks: bad.map(id => ({ id, title: 'T', awaiting: 'answer' })) },
    { slug: 'alpha', status: 'active', awaiting_close: false, tasks: [] },
  ] }
  const w = world(snap)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const got = copies(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const keys = (await ui.findAll({ type: 'Button' })).map((b: any) => b.key)
  expect(new Set(keys).size).toBe(keys.length)
  const pressable = keys.filter((k: string) => k.startsWith('copy-'))
  expect(pressable.length).toBe(9)
  // The two good `alpha` rows rank first (it needs you) and last.
  for (const key of pressable.filter((k: string) => k !== 'copy-project-0' && k !== 'copy-project-8')) {
    await ui.press({ key })
    expect(await footer(ui)).toEqual(['copy refused: bad ref'])
  }
  expect(got).toEqual([])
  // The other direction: a good slug on the same board still copies.
  await ui.press({ key: 'copy-project-8' })
  expect(got).toEqual([{ text: 'alpha', surface: 'terminal' }])
  await ui.unmount()
})

for (const [channel, answer, want] of [
  ['resolves isCopied: false', () => ({ value: { isCopied: false, reason: 'no-clipboard' } }), /^copy failed: no-clipboard$/],
  ['rejects (a hook denies it)', () => ({ deny: 'not here' }), /^copy failed: \S/],
  ['throws', () => { throw new Error('boom') }, /^copy failed: \S/],
] as const) {
  test('FAILED COPY SHOWN: a copy that ' + channel + ' is drawn, never `copied`', ONLY, async ($, on) => {
    const w = world(SNAP)
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    copies(on, answer as any)
    await open($)
    const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
    await ui.press({ key: 'copy-project-0' })
    const lines = await footer(ui)
    expect(lines.length).toBe(1)
    expect(lines[0]).toMatch(want)
    expect(cols(lines[0] ?? '')).toBeLessThanOrEqual(45)
    await ui.unmount()
  })
}

test('FOOTER: a copy replaces the Answer line and an Answer the copy line; a re-read clears it; an unconfirmed copy is `copy sent`', ONLY, async ($, on) => {
  const w = world(SNAP)
  const clock = mock.clock(on, { now: GENERATED })
  stubs(on, w, true, () => clock.sleep(1000))
  let confirm = true
  copies(on, () => ({ value: confirm ? { isCopied: true } : {} }))
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await ui.press({ key: 'answer' })
  expect(await footer(ui)).toEqual(['answer queued'])
  await ui.press({ key: 'copy-project-1' })
  expect(await footer(ui)).toEqual(['copied: beta'])
  await clock.advance(1000)
  w.onRun = () => { throw new Error('busy') }
  await ui.press({ key: 'answer' })
  expect(await footer(ui)).toEqual(['answer queued'])
  await ui.press({ key: 'copy-project-1' })
  expect(await footer(ui)).toEqual(['copied: beta'])
  await clock.advance(1000)
  expect((await footer(ui)).map(l => l.replace(/:.*/, ':'))).toEqual(['answer refused:'])
  await ui.press({ key: 'copy-project-1' })
  expect(await footer(ui)).toEqual(['copied: beta'])
  await ui.press({ key: 'refresh' })
  expect(await footer(ui)).toEqual([])
  confirm = false
  await ui.press({ key: 'copy-project-1' })
  expect(await footer(ui)).toEqual(['copy sent beta'])
  await ui.unmount()
})

// Two need rows, a closed project, a project waiting on its close, nobody working.
function needSnap(title: string) {
  return {
    ...SNAP, counts: { projects: 3, tasks: 2, awaiting: 2 },
    projects: [
      { slug: 'leaner-prompts', title: 'Leaner prompts', status: 'active', awaiting_close: false, phase_progress: { done: 0, total: 0 },
        tasks: [{ id: 'task-007', title, status: 'blocked', in_flight: false, awaiting: 'unblock', prs: [] }] },
      { slug: 'article-batch-8-hygiene', title: 'Article batch 8', status: 'active', awaiting_close: true, phase_progress: { done: 0, total: 0 },
        tasks: [{ id: 'task-001', title: 'Done', status: 'done', in_flight: false, awaiting: '', prs: [] }] },
      { slug: 'article-evaluation', title: 'Article evaluation', status: 'done', awaiting_close: false, phase_progress: { done: 0, total: 0 }, tasks: [] },
    ],
  }
}

test('a closable project inside closeAfterDays shows done in PROJECTS, before and past the delay', ONLY, async ($, on) => {
  const snap = needSnap('Judge the trims')
  const held = { ...snap, projects: snap.projects.map(p => p.slug === 'article-batch-8-hygiene' ? { ...p, closable: true, awaiting_close: false } : { ...p, closable: false }) }
  const w = world(held)
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(rows).toContain('✓ article-batch-8-hygiene' + ' '.repeat(16) + 'done')
  await ui.unmount()

  // Past the delay, `closable` and `awaiting_close` agree.
  const due = { ...held, projects: held.projects.map(p => p.closable ? { ...p, awaiting_close: true } : p) }
  w.files.set(SNAPSHOT, { text: JSON.stringify(due), mtimeMs: 2000 })
  w.files.set(COUNTS, { text: JSON.stringify(countsOf(due)), mtimeMs: 2000 })
  const ui2 = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await ui2.press({ key: 'refresh' })
  const r2 = await rowsOf(ui2)
  expect(r2).toContain('✓ article-batch-8-hygiene' + ' '.repeat(16) + 'done')
  await ui2.unmount()
})

// The owner's case: a long IN PROGRESS and IN REVIEW title beside a role, and a short row.
const LONG = 'iPhone capability proof: real text recognition and App Attest in a signed build on a real device, with the evidence attached'
function longSnap() {
  const t = (id: string, title: string, status: string, pr_mergeable = 'MERGEABLE') =>
    ({ id, title, status, assignee: 'software-engineer', in_flight: false, pr_mergeable, awaiting: '', prs: [{ repo: 'o/r', number: 9, url: 'https://github.com/o/r/pull/9' }] })
  return {
    ...SNAP, counts: { projects: 1, tasks: 4, awaiting: 0 },
    projects: [{ slug: 'alpha', title: 'Alpha', status: 'active', awaiting_close: false, phase_progress: { done: 0, total: 0 },
      tasks: [t('task-001', LONG, 'in-progress'), t('task-002', LONG, 'in-review'), t('task-003', LONG, 'in-review', 'CONFLICTING'), t('task-004', 'Merge me', 'in-review')] }],
  }
}
// A section's rows: from the line after its heading's blank to the next blank.
function section(rows: string[], h: string): string[] {
  const at = rows.findIndex(r => r.startsWith(h)) + 2
  const rest = rows.slice(at)
  return rest.slice(0, rest.indexOf(' '))
}

test('IN PROGRESS and IN REVIEW wrap like NEEDS YOU: under the title, the right cell kept on line one, three lines at most', ONLY, async ($, on) => {
  const w = world(longSnap())
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  const prog = rows.slice(rows.indexOf('   1 working · 1 idle · 0 dead') + 2)
  expect(prog.slice(0, prog.indexOf(' '))).toEqual([
    '   software-engineer  iPhone' + ' '.repeat(10) + 'working',
    '                      capability proof: real',
    '                      text recognition and A…',
  ])
  expect(section(rows, 'IN REVIEW')).toEqual([
    '   software-engineer  iPhone capability',
    '                      proof: real text',
    '                      recognition and App At…',
    '   software-engineer  iPhone  PR CONFLICTING',
    '                      capability proof: real',
    '                      text recognition and A…',
    '   software-engineer  Merge me',              // a short row, byte for byte as before
  ])
  await ui.unmount()

  for (const body of [45, 100]) {
    const u = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: body }, surface: 'terminal' })
    const r = await rowsOf(u)
    const left = ((await u.drawn()) as any).props.paddingLeft
    for (const x of r) expect(left + cols(x)).toBeLessThanOrEqual(body - 2)
    const p = r.slice(r.indexOf('   1 working · 1 idle · 0 dead') + 2)
    for (const sec of [p.slice(0, p.indexOf(' ')), section(r, 'IN REVIEW')]) {
      expect(sec[0]).toMatch(/^ {3}software-engineer {2}iPhone/)
      for (const x of sec) expect(x).toMatch(/^ {3}software-engineer {2}\S|^ {22}\S/)
    }
    await u.unmount()
  }
})

test('STALE SNAPSHOT: a row sits under the section counts.json counts it in, not the one the snapshot says', ONLY, async ($, on) => {
  const path = 'projects/loopd-update-command/tasks/task-001.md'
  const snap = { ...SNAP, projects: [{ slug: 'loopd-update-command', title: 'Update command', status: 'active', awaiting_close: false, phase_progress: { done: 0, total: 0 },
    tasks: [{ id: 'task-001', title: 'Add /loopd:update', status: 'in-progress', assignee: 'software-engineer', in_flight: true, pr_mergeable: 'MERGEABLE', awaiting: '', prs: [] }] }] }
  const counts = { ...(countsOf(snap) as any), in_progress: 0, in_review: 2, sessions: { working: 0, idle: 1, dead: 0, tick_working: 0 },
    task_sessions: { [path]: 'idle' },
    task_status: { [path]: 'in-review', 'projects/gone/tasks/task-009.md': 'in-review', 'projects/x/tasks/task-1.md': 'done', 'projects/../tasks/t.md': 'in-review' } }
  const w = world(snap, true, counts)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(rows.slice(rows.indexOf('IN PROGRESS (0)'), rows.indexOf('IN PROGRESS (0)') + 6)).toEqual(['IN PROGRESS (0)', ' ', '   0 working · 1 idle · 0 dead', ' ', '   nothing right now', ' '])
  // The snapshot names the row it has; one it lacks is `<slug> · <task id>`; a bad key or word is dropped.
  expect(section(rows, 'IN REVIEW (2)')).toEqual(['   software-engineer  Add /loopd:update', '   gone · task-009'])
  await ui.unmount()
})

const REFRESHED = new Date(GENERATED - 22 * 60000).toISOString().replace(/\.\d{3}Z$/, 'Z')
for (const [at, want] of [[REFRESHED, 'NEEDS YOU (0) · refreshed 23 min ago'], ['never', 'NEEDS YOU (0) · refreshed never'],
  [undefined, 'NEEDS YOU (0)'], ['soon', 'NEEDS YOU (0)']] as const) {
  test('NEEDS YOU with awaiting_refreshed_at ' + (at === undefined ? 'absent' : JSON.stringify(at === REFRESHED ? '22 min old' : at)) + ' draws ' + JSON.stringify(want) + ', the header keeping its own age', ONLY, async ($, on) => {
    const snap: any = needSnap('x')
    snap.projects = snap.projects.slice(2)
    if (at !== undefined) snap.awaiting_refreshed_at = at
    stubs(on, world(snap))
    mock.clock(on, { now: GENERATED + 60000 })
    await open($)
    const rows = await rowsOf(await $.ui.mount({ ...NARROW, surface: 'terminal' }))
    expect(rows[3]).toBe(' '.repeat(36) + '1 min ago')
    expect(rows.filter(r => r.startsWith('NEEDS YOU'))).toEqual([want])
  })
}

test('with nothing needing you: NEEDS YOU (0) and a dim nothing, never hidden; the two session sections show (0) too', ONLY, async ($, on) => {
  const snap = needSnap('x')
  snap.projects = snap.projects.slice(2)
  const w = world(snap)
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(rows).toEqual([...header(45), ' '.repeat(36) + '1 min ago', ' ', 'PROJECTS (1)', ' ',
    '✓ article-evaluation' + ' '.repeat(19) + 'closed', ' ', ' ', 'IN PROGRESS (0)', ' ', '   1 working · 1 idle · 0 dead', ' ', '   nothing right now', ' ', ' ',
    'IN REVIEW (0)', ' ', '   none', ' ', ' ', 'NEEDS YOU (0)', ' ', '   nothing', ' ', '─'.repeat(45), ' ', NEVER, ' '])
  expect(await shown(ui)).not.toMatch(/PROJECTS \(0\)|none in /)
  const all = await ui.findAll({ type: 'Text' })
  const look = (t: string) => all.filter((el: any) => el.text === t).map((el: any) => el.props.color)
  expect(look('   nothing')).toEqual(look('   none'))              // the same dim grey
  expect(look('   nothing')).toEqual(['#6c7488'])
  await ui.unmount()
})

test('the poll re-reads each file only when its mtime moved, and Refresh re-reads both', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  await open($)
  expect(w.reads).toBe(4)   // the config and the stamped VERSION are read on open and Refresh only
  // Three polls over unchanged files: stat only, no read.
  await clock.advance(5000)
  await clock.advance(5000)
  await clock.advance(5000)
  expect(w.reads).toBe(4)
  // The writer rewrote the snapshot: the next poll reads it alone and the drawing follows.
  const moved = JSON.parse(JSON.stringify(SNAP)); moved.projects[0].slug = 'renamed'
  w.files.set(SNAPSHOT, { text: JSON.stringify(moved), mtimeMs: 2000 })
  await clock.advance(5000)
  expect(w.reads).toBe(5)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await shown(ui)).toContain('renamed')
  // The status line rewrote counts.json: the next poll reads it alone, and the numbers follow.
  w.files.set(COUNTS, { text: JSON.stringify({ ...(countsOf(SNAP) as any), in_progress: 9 }), mtimeMs: 3000 })
  await clock.advance(5000)
  expect(w.reads).toBe(6)
  expect(await shown(ui)).toContain(' (9)')
  // Refresh reads both, even with no mtime change.
  await ui.press({ key: 'refresh' })
  expect(w.reads).toBe(10)
  // Nothing was run or submitted by a timer or a refresh.
  expect(w.submitted).toEqual([])
  expect(w.prompted).toEqual([])
  await ui.unmount()
})

// A reload (/reload-plugins, a plugin update) starts the module over with the pane still up:
// nothing runs /pane, the first thing that happens is a draw. Through 4.13.1 that draw read
// once and nothing polled again, so the pane froze until Refresh.
test('RELOADED WITH THE PANE UP: the first draw starts the poll; a task moving to review is drawn with no /pane and no Refresh', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  await $.session.start({ surface: 'terminal', isInteractive: true, cwd: CWD })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await clock.advance(1)
  expect(w.reads).toBe(4)
  const review = async () => (await rowsOf(ui)).filter(r => r.includes('Ship the widget'))
  expect(await shown(ui)).toContain('IN REVIEW (1)')
  // An idle tree: three polls stat the two files and read nothing.
  await clock.advance(5000)
  await clock.advance(5000)
  await clock.advance(5000)
  expect(w.reads).toBe(4)
  // A turn moved task-001's document to in-review; refresh-state.sh rewrote both files.
  const moved = JSON.parse(JSON.stringify(SNAP)); moved.projects[0].tasks[0].status = 'in-review'
  w.files.set(SNAPSHOT, { text: JSON.stringify(moved), mtimeMs: 2000 })
  w.files.set(COUNTS, { text: JSON.stringify({ ...(countsOf(moved) as any), task_status: {
    'projects/alpha/tasks/task-003.md': 'in-review', 'projects/alpha/tasks/task-001.md': 'in-review' } }), mtimeMs: 2000 })
  await clock.advance(5000)
  expect(w.reads).toBe(6)
  expect(await shown(ui)).toContain('IN REVIEW (2)')
  expect(await review()).toHaveLength(1)
  // The poll is the pane's own now: /pane closes it, as it would one /pane opened.
  await pane($)
  expect(w.closed).toBe(1)
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('where no surface places the pane, one transcript line carries the summary', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w, false)   // a narrow terminal: the pane is open but waits undrawn
  mock.clock(on)
  await open($)
  expect(w.logged).toEqual(['loopd board: 2 project(s) · 4 task(s) · 3 awaiting you'])
})

test('a non-interactive session registers the command and says nothing', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  mock.clock(on)
  await $.session.start({ surface: 'terminal', isInteractive: false, cwd: CWD })
  expect(w.registered).toEqual(['pane'])
  expect(w.logged).toEqual([])
  expect(w.reads).toBe(0)
  expect(w.submitted).toEqual([])
})

// ---------------------------------------------------------------- the Metrics view
// Shape: docs/metrics.md
const MET = {
  schema_version: 2,
  generated_at: '2026-10-08T00:50:03Z',
  headline: {
    delegation_share: '62% role agents', tokens_per_merged_pr: '132k',
    idle_tick_spend: '? (548 idle ticks, none measured)', top_block_cause: 'owner · 3', self_merge_rate: '—',
  },
  delegation: { source: 'ledger+dispatch', stale: false, share_role_agents: 0.62 },
  time: { source: 'task docs+ledger', stale: false },
  tokens: { source: 'ledger+total', stale: false, merged_prs: { per_pr: 132000 } },
  idle_tick_spend: { source: 'ledger', stale: false, idle_ticks: 548, measured: 0 },
  blocked_by_cause: { source: 'task docs+merge holds', stale: false, top: 'owner' },
  owner_response: { source: 'answered_questions', stale: false },
  self_merge: { source: 'none', stale: false },
  quality: { source: 'none', stale: false },
  kb_efficiency: { source: 'citations+total', stale: false, label: 'estimate' },
  tasks: {}, projects: {},
  periods: { '2026-08': { ticks: 10 }, '2026-09': { ticks: 20 }, '2026-10': { ticks: 30 } },
}
function metricsWorld(snapshot: unknown | null = SNAP, met: unknown | null = MET): World {
  const w = world(snapshot)
  if (met !== null) w.files.set(METRICS, { text: typeof met === 'string' ? met : JSON.stringify(met), mtimeMs: 700 })
  w.readOf = []; w.statOf = []
  return w
}
async function screen(ui: any): Promise<string[]> {
  return (await ui.drawn()).children.flatMap((c: any) =>
    c.props && c.props.key === 'views' ? c.children.map(flat)
      : c.props && c.props.key === 'buttons' ? [c.children.map(flat).join(' '.repeat(c.props.columnGap))]
        : [flat(c)])
}
const metricsRows = async (ui: any) => {
  const s = (await screen(ui)).slice(2, -6)
  const b = s[0] === LOGO[0] ? s.slice(3) : s
  return b[0] === ' ' ? b.slice(1) : b
}
const ageRow = (a: string, w = 45) => ' '.repeat(w - cols(a)) + a
async function showMetrics($: any, w: World, view: any = NARROW) {
  await open($)
  const ui = await $.ui.mount({ ...view, surface: 'terminal' })
  await ui.press({ key: 'view-metrics' })
  return ui
}
const metricsReads = (w: World) => w.readOf!.filter(p => p === METRICS).length

test('METRICS VIEW: Projects and Metrics are plain buttons with no hotkey; Projects opens, Metrics draws the headline at 45 columns', ONLY, async ($, on) => {
  const w = metricsWorld()
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const first = await screen(ui)
  expect(first.slice(0, 3)).toEqual(['▸ Projects    Metrics', ' ', header(45)[0]])
  expect(w.statOf).not.toContain(METRICS)
  const views = (await ui.findAll({ type: 'Button' })).filter((b: any) => String(b.key).startsWith('view-'))
  expect(views.map((b: any) => [b.key, b.props.label, b.props.hotkey, b.props.plain])).toEqual([
    ['view-projects', 'Projects', undefined, true], ['view-metrics', 'Metrics', undefined, true]])

  await ui.press({ key: 'view-metrics' })
  const drawn = await screen(ui)
  expect(drawn).toEqual([
    '  Projects  ▸ Metrics',
    ' ',
    ...header(45),
    ageRow('12 min ago'),
    ' ',
    'METRICS',
    ' ',
    'Delegation' + ' '.repeat(20) + '62% role agents',
    'Tokens per merged PR' + ' '.repeat(21) + '132k',
    'Idle-tick spend',
    '   ? (548 idle ticks, none measured)',
    'Top block cause' + ' '.repeat(21) + 'owner · 3',
    'Self-merge rate' + ' '.repeat(29) + '—',
    ' ',
    '─'.repeat(45),
    ' ',
    NEVER,
    '✎ Answer Questions  ↻ Refresh  ✕ Close Pane',
    ' ',
  ])
  for (const r of drawn) expect(cols(r)).toBeLessThanOrEqual(45)
  expect(drawn.join('\n')).not.toMatch(/2026-0|trend/)
  expect(await ui.find({ key: 'view-metrics' }).then((b: any) => b.props.hotkey)).toBeUndefined()
  const before = w.reads
  await ui.press({ key: 'view-metrics' })
  expect(w.reads).toBe(before)
  await ui.press({ key: 'view-projects' })
  expect((await screen(ui)).slice(0, 2)).toEqual(['▸ Projects    Metrics', ' '])
  expect(await shown(ui)).toContain('PROJECTS (6)')
  await ui.unmount()
})

const METRICS_LINES: [string, unknown, RegExp][] = [
  ['not JSON', '{ not json', /^\.loopd\/METRICS\.json is not valid JSON — the next metrics\.sh run overwrites it$/],
  ['an array', '[1, 2]', /^\.loopd\/METRICS\.json is not a JSON object/],
  ['schema_version 1', { ...MET, schema_version: 1 }, /^\.loopd\/METRICS\.json has schema_version 1; this pane reads 2 and 3 and 4 and 5 and 6 and 7 and 8$/],
  ['schema_version "2"', { ...MET, schema_version: '2' }, /^\.loopd\/METRICS\.json has schema_version "2"; this pane reads 2 and 3 and 4 and 5 and 6 and 7 and 8$/],
  ['no schema_version', { headline: MET.headline }, /^\.loopd\/METRICS\.json has schema_version none; this pane reads 2 and 3 and 4 and 5 and 6 and 7 and 8$/],
  ['schema_version 9', { ...MET, schema_version: 9 }, /^\.loopd\/METRICS\.json has schema_version 9; this pane reads 2 and 3 and 4 and 5 and 6 and 7 and 8$/],
]
// METRICS.json absent: [name, snapshot, config, lock age in ms or null, failure marker or null, the one line]
const NOT_COMPUTED = /^metrics not computed yet — the next session turn computes them\.$/
const ABSENT: [string, unknown | null, string, number | null, string | null, RegExp][] = [
  ['no SNAPSHOT.json is OFF', null, '{}', null, null, /^metrics OFF — no \.loopd\/SNAPSHOT\.json\. The board switch turns them on: `touch \.loopd\/SNAPSHOT\.json` in the bundle root\.$/],
  ['no SNAPSHOT.json is OFF, lock or not', null, '{}', 1000, null, /^metrics OFF — no \.loopd\/SNAPSHOT\.json\./],
  ['board false is OFF', SNAP, '{"board": false}', 1000, 'exit 2 close none\n', /^metrics OFF — `board` is false in instance\.config\.json\. To turn them on, remove the key and `touch \.loopd\/SNAPSHOT\.json`; \/loopd:update deletes the file while the key is there\.$/],
  ['board false and no SNAPSHOT.json (the stamp converted it) names the key, not touch alone', null, '{"board": false}', null, null, /^metrics OFF — `board` is false/],
  ['board false in a config that does not parse is OFF', SNAP, '{"board":\n false, ', null, null, /^metrics OFF — `board` is false/],
  ['board on, no run in flight is not computed yet', SNAP, '{"board": true}', null, null, NOT_COMPUTED],
  ['a config that does not parse is not OFF', SNAP, '{ broken', null, null, NOT_COMPUTED],
  ['a live lock is computing…', SNAP, '{}', 9 * 60000, 'exit 2 close none\n', /^computing… — this view redraws when \.loopd\/METRICS\.json lands\.$/],
  ['a lock older than 10 minutes is not computing', SNAP, '{}', 10 * 60000, null, NOT_COMPUTED],
  ['a failed run names its exit code', SNAP, '{}', null, 'exit 2 close 2026-10-08T00:00:00Z\n', /^metrics not computed — last run failed \(exit 2\)\. `metrics\.sh \.` in the bundle root prints why\.$/],
  ['a failure marker of another shape is ignored', SNAP, '{}', null, 'exit two\n', NOT_COMPUTED],
]
for (const [name, snapshot, config, lockAge, failed, want] of ABSENT) {
  test('METRICS ABSENT: ' + name + ', one line, the ledger never read', ONLY, async ($, on) => {
    const w = metricsWorld(snapshot, null)
    w.files.set(CONFIG, { text: config, mtimeMs: 2 })
    if (lockAge !== null) w.files.set(METRICS_LOCK, { text: '', mtimeMs: GENERATED - lockAge })
    if (failed !== null) w.files.set(METRICS_FAILED, { text: failed, mtimeMs: 3 })
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    const ui = await showMetrics($, w)
    const body = await metricsRows(ui)
    expect(body).toHaveLength(1)
    expect(body[0]).toMatch(want)
    expect([...w.statOf!, ...w.readOf!].filter(p => /log\.md$/.test(p))).toEqual([])
    expect(w.submitted).toEqual([])
    await ui.unmount()
  })
}

test('METRICS ABSENT: computing… redraws from the file on the first poll after it lands; config and marker are read once, not per poll', ONLY, async ($, on) => {
  const w = metricsWorld(SNAP, null)
  w.files.set(METRICS_LOCK, { text: '', mtimeMs: GENERATED })
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  expect((await metricsRows(ui))[0]).toMatch(/^computing…/)
  await clock.advance(5000)
  await clock.advance(5000)
  expect((await metricsRows(ui))[0]).toMatch(/^computing…/)
  expect(w.readOf!.filter(p => p === CONFIG || p === METRICS_FAILED).length).toBeLessThanOrEqual(2)
  w.files.delete(METRICS_LOCK)
  w.files.set(METRICS, { text: JSON.stringify(MET), mtimeMs: 900 })
  await clock.advance(5000)
  const body = await metricsRows(ui)
  expect(body[0]).toMatch(/^ +\d+ min ago$/)
  expect(body.join('\n')).toContain('132k')
  expect(metricsReads(w)).toBe(1)
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('METRICS ABSENT: a config read that fails is not cached; the next poll reads it again and draws OFF', ONLY, async ($, on) => {
  const w = metricsWorld(SNAP, null)
  w.files.set(CONFIG, { text: '{"board": false}', mtimeMs: 2 })
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  w.failReads = new Set([CONFIG])
  await ui.press({ key: 'view-metrics' })
  expect((await metricsRows(ui))[0]).toMatch(NOT_COMPUTED)
  await clock.advance(5000)
  expect((await metricsRows(ui))[0]).toMatch(/^metrics OFF — `board` is false/)
  await ui.unmount()
})

// A METRICS.json left on disk is never drawn while the switch is off: [name, snapshot, config]
const OFF_WITH_FILE: [string, unknown | null, string, RegExp][] = [
  ['no SNAPSHOT.json', null, '{}', /^metrics OFF — no \.loopd\/SNAPSHOT\.json\./],
  ['board false', SNAP, '{"board": false}', /^metrics OFF — `board` is false/],
]
for (const [name, snapshot, config, want] of OFF_WITH_FILE) {
  test('METRICS OFF WITH A FILE: ' + name + ' draws the one OFF line, never the figures', ONLY, async ($, on) => {
    const w = metricsWorld(snapshot)
    w.files.set(CONFIG, { text: config, mtimeMs: 2 })
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    const ui = await showMetrics($, w)
    const body = await metricsRows(ui)
    expect(body).toHaveLength(1)
    expect(body[0]).toMatch(want)
    expect(metricsReads(w)).toBe(0)
    await ui.unmount()
  })
}

test('METRICS VIEW: a stale file under a live lock keeps its figures and draws computing… for the age, then the new file on the first poll after its mtime moves', ONLY, async ($, on) => {
  const w = metricsWorld()
  w.files.set(METRICS_LOCK, { text: '', mtimeMs: GENERATED })
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  let body = await metricsRows(ui)
  expect(body[0]).toBe(ageRow('computing…'))
  expect(body.join('\n')).toContain('132k')
  w.files.delete(METRICS_LOCK)
  w.files.set(METRICS, { text: JSON.stringify({ ...MET, generated_at: SNAP.generated_at, headline: { ...MET.headline, tokens_per_merged_pr: '140k' } }), mtimeMs: 900 })
  await clock.advance(5000)
  body = await metricsRows(ui)
  expect(body[0]).toBe(ageRow('just now'))
  expect(body.join('\n')).toContain('140k')
  expect(metricsReads(w)).toBe(2)
  w.files.set(METRICS_LOCK, { text: '', mtimeMs: GENERATED - 11 * 60000 })
  await clock.advance(5000)
  expect((await metricsRows(ui))[0]).toBe(ageRow('just now'))
  await ui.unmount()
})
// ---------------------------------------------------------------- Refresh in the Metrics view
const SID = 'aaaaaaaa-1111-2222-3333-444444444444'
const REQUESTED = 'refresh requested — the next session turn computes it'
function asking(on: any, sid: string | null = SID): Map<string, unknown> {
  const store = new Map<string, unknown>()
  on('session.id', () => ({ value: sid }))
  on('store.set', (_$: any, e: any) => { store.set(e.key, e.value); return { value: undefined } })
  return store
}
const asText = async (ui: any) => (await metricsRows(ui)).join(' ')

test('METRICS REFRESH: a press in the Metrics view writes one store record per bundle, whole-second UTC, the newest winning; the Projects view writes none', ONLY, async ($, on) => {
  const w = metricsWorld()
  stubs(on, w)
  const store = asking(on)
  const clock = mock.clock(on, { now: GENERATED + 1500 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await ui.press({ key: 'refresh' })
  expect(store.size).toBe(0)
  await ui.press({ key: 'view-metrics' })
  await ui.press({ key: 'refresh' })
  expect([...store.entries()]).toEqual([['loopd.metrics.refresh.' + CWD, { sessionId: SID, at: '2026-10-08T01:02:04Z' }]])
  await clock.advance(61000)
  await ui.press({ key: 'refresh' })
  expect([...store.entries()]).toEqual([['loopd.metrics.refresh.' + CWD, { sessionId: SID, at: '2026-10-08T01:03:05Z' }]])
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('METRICS REFRESH: no session id writes no record and says so', ONLY, async ($, on) => {
  const w = metricsWorld()
  stubs(on, w)
  const store = asking(on, null)
  mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  await ui.press({ key: 'refresh' })
  expect(store.size).toBe(0)
  expect(await asText(ui)).not.toContain('refresh requested')
  expect(await shown(ui)).toContain('metrics refresh not requested — no session id')
  await ui.unmount()
})

test('METRICS REFRESH: requested until the served marker holds the request, computing… until a newer file lands, then its figures', ONLY, async ($, on) => {
  const w = metricsWorld()
  stubs(on, w)
  asking(on)
  const clock = mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  await ui.press({ key: 'refresh' })
  let body = await metricsRows(ui)
  expect(body[0]).toBe(ageRow('12 min ago'))
  expect(body.slice(1, 3).join(' ')).toBe(REQUESTED)
  w.files.set(METRICS_SERVED, { text: 'an earlier request\n', mtimeMs: 800 })
  await clock.advance(5000)
  expect(await asText(ui)).toContain(REQUESTED)
  w.files.set(METRICS_SERVED, { text: SNAP.generated_at + '\n', mtimeMs: 801 })
  await clock.advance(5000)
  body = await metricsRows(ui)
  expect(body[0]).toBe(ageRow('computing…'))
  expect(body.join(' ')).not.toContain(REQUESTED)
  expect(body.join('\n')).toContain('132k')
  w.files.set(METRICS, { text: JSON.stringify({ ...MET, generated_at: SNAP.generated_at, headline: { ...MET.headline, tokens_per_merged_pr: '140k' } }), mtimeMs: 900 })
  await clock.advance(5000)
  body = await metricsRows(ui)
  expect(body[0]).toBe(ageRow('just now'))
  expect(body.join('\n')).toContain('140k')
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('METRICS REFRESH: a failed request run shows its exit code with the file present', ONLY, async ($, on) => {
  const w = metricsWorld()
  stubs(on, w)
  asking(on)
  const clock = mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  await ui.press({ key: 'refresh' })
  w.files.set(METRICS_SERVED, { text: SNAP.generated_at + '\n', mtimeMs: 800 })
  w.files.set(METRICS_FAILED, { text: 'exit 2 request ' + SNAP.generated_at + '\n', mtimeMs: 801 })
  await clock.advance(5000)
  const body = await metricsRows(ui)
  expect(body[0]).toBe(ageRow('12 min ago'))
  expect(body.join(' ')).toContain('refresh not computed — last run failed (exit 2).')
  expect(body.join('\n')).toContain('132k')
  await ui.unmount()
})

test('METRICS REFRESH: with no file, requested, then computing… once served, then the failed run', ONLY, async ($, on) => {
  const w = metricsWorld(SNAP, null)
  stubs(on, w)
  asking(on)
  const clock = mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  expect(await asText(ui)).toMatch(/^metrics not computed yet/)
  await ui.press({ key: 'refresh' })
  expect(await asText(ui)).toBe(REQUESTED)
  w.files.set(METRICS_SERVED, { text: SNAP.generated_at + '\n', mtimeMs: 800 })
  await clock.advance(5000)
  expect(await asText(ui)).toMatch(/^computing… — this view redraws/)
  w.files.set(METRICS_FAILED, { text: 'exit 3 request ' + SNAP.generated_at + '\n', mtimeMs: 801 })
  await clock.advance(5000)
  expect(await asText(ui)).toMatch(/^metrics not computed — last run failed \(exit 3\)/)
  await ui.unmount()
})

for (const [name, met, want] of METRICS_LINES) {
  test('METRICS VIEW: ' + name + ' is one line, naming no tick', ONLY, async ($, on) => {
    const w = metricsWorld(SNAP, met)
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    const ui = await showMetrics($, w)
    const body = await metricsRows(ui)
    expect(body).toHaveLength(1)
    expect(body[0]).toMatch(want)
    expect(body[0]).not.toMatch(/tick/i)
    await ui.unmount()
  })
}

// ---------------------------------------------------------------- Refresh in the Projects view
const QUEUE_SERVED = CWD + '/.loopd/.merged-read/served'
const QUEUE_FAILED = CWD + '/.loopd/.merged-read/failed'
const QUEUE_ASKED = 'refresh requested — the next session turn rebuilds the queue'
const QUEUE_TICK = 'refresh: a tick holds the lock — the tick rebuilds the queue'
const PRESSED = '2026-10-08T01:02:04Z'
const block = (title: string) => JSON.stringify({ renderer: 'bash', rendered: 'ℹ️ **Needs you:**\n- #1 ❓ **answer** — ' + title + ' · Recommend: y `ans 1`\n' })
function queueWorld(): World {
  const w = world(SNAP)
  w.files.set(AWAITING_MD, { text: '# Awaiting you\n', mtimeMs: 1900 })
  w.files.set(AWAITING_JSON, { text: block('Colour'), mtimeMs: 2000 })
  return w
}
async function pressQueue($: any, on: any, w: World) {
  stubs(on, w)
  const store = asking(on)
  const clock = mock.clock(on, { now: GENERATED + 1500 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await ui.press({ key: 'refresh' })
  return { store, clock, ui, text: async () => (await rowsOf(ui)).join(' ') }
}

test('QUEUE REFRESH: a press in the Projects view writes one store record and starts nothing; the Metrics view writes no queue record', ONLY, async ($, on) => {
  const w = queueWorld()
  const { store, clock, ui, text } = await pressQueue($, on, w)
  expect([...store.entries()]).toEqual([['loopd.awaiting.refresh.' + CWD, { sessionId: SID, at: PRESSED }]])
  expect(await text()).toContain(QUEUE_ASKED)
  expect(w.submitted).toEqual([])
  await clock.advance(61000)
  await ui.press({ key: 'view-metrics' })
  await ui.press({ key: 'refresh' })
  expect(store.get('loopd.awaiting.refresh.' + CWD)).toEqual({ sessionId: SID, at: PRESSED })
  expect([...store.keys()]).toEqual(['loopd.awaiting.refresh.' + CWD, 'loopd.metrics.refresh.' + CWD])
  await ui.unmount()
})

test('QUEUE REFRESH: served, the line goes, the new block is drawn and NEEDS YOU reads refreshed just now off awaiting_updated_at', ONLY, async ($, on) => {
  const w = queueWorld()
  w.files.set(SNAPSHOT, { text: JSON.stringify({ ...SNAP, awaiting_refreshed_at: REFRESHED }), mtimeMs: 1000 })
  const { clock, ui, text } = await pressQueue($, on, w)
  expect((await rowsOf(ui)).find(r => r.startsWith('NEEDS YOU'))).toMatch(/· refreshed 22 min ago$/)
  w.files.set(QUEUE_SERVED, { text: PRESSED + '\n', mtimeMs: 3000 })
  w.files.set(AWAITING_MD, { text: '# Awaiting you\n', mtimeMs: 2900 })
  w.files.set(AWAITING_JSON, { text: block('Size'), mtimeMs: 3000 })
  w.files.set(SNAPSHOT, { text: JSON.stringify({ ...SNAP, awaiting_refreshed_at: REFRESHED, awaiting_updated_at: PRESSED }), mtimeMs: 3000 })
  await clock.advance(5000)
  const t = await text()
  expect(t).not.toContain('refresh requested')
  expect(t).toContain('Size')
  expect((await rowsOf(ui)).find(r => r.startsWith('NEEDS YOU'))).toMatch(/· refreshed just now$/)
  await ui.unmount()
})

test('QUEUE REFRESH: a tick holding the lock draws the one refusal line, and the block stays', ONLY, async ($, on) => {
  const w = queueWorld()
  const { clock, text } = await pressQueue($, on, w)
  w.files.set(QUEUE_FAILED, { text: PRESSED + ' tick\n', mtimeMs: 3000 })
  await clock.advance(5000)
  const t = await text()
  expect(t).toContain(QUEUE_TICK)
  expect(t).not.toContain('refresh requested')
  expect(t).not.toContain('refresh failed')
  expect(t).toContain('Colour')
})

test('QUEUE REFRESH: a failed rebuild draws refresh failed and keeps the last block through the removed AWAITING.json, until a newer one lands', ONLY, async ($, on) => {
  const w = queueWorld()
  const { clock, text } = await pressQueue($, on, w)
  w.files.delete(AWAITING_JSON)
  w.files.set(AWAITING_MD, { text: '# Awaiting you\n', mtimeMs: 2500 })
  await clock.advance(5000)
  expect(await text()).toContain('Colour')
  w.files.set(QUEUE_FAILED, { text: PRESSED + ' build-awaiting.sh exit 3\n', mtimeMs: 3000 })
  await clock.advance(5000)
  let t = await text()
  expect(t).toContain('refresh failed: build-awaiting.sh exit 3')
  expect(t).toContain('Colour')
  expect(t).not.toContain(ROWS_HINT.trim())
  w.files.set(AWAITING_JSON, { text: block('Size'), mtimeMs: 4000 })
  await clock.advance(5000)
  t = await text()
  expect(t).not.toContain('refresh failed')
  expect(t).toContain('Size')
  expect(t).not.toContain('Colour')
})

test('QUEUE REFRESH: with the queue off or AWAITING.md absent a press says so and writes no record', ONLY, async ($, on) => {
  const w = queueWorld()
  w.files.delete(AWAITING_MD)
  const { store, text } = await pressQueue($, on, w)
  expect(store.size).toBe(0)
  expect(await text()).toContain('refresh: the queue is off')
})
test('QUEUE REFRESH: with the board off (no SNAPSHOT.json) a press writes no record, since nothing would serve it', ONLY, async ($, on) => {
  const w = queueWorld()
  w.files.delete(SNAPSHOT)
  const { store, text } = await pressQueue($, on, w)
  expect(store.size).toBe(0)
  expect(await text()).toContain('refresh: no board, so nothing serves it')
  expect(await text()).not.toContain('refresh requested')
})

test('QUEUE REFRESH: a later press from another pane settles this one; an older marker does not', ONLY, async ($, on) => {
  const w = queueWorld()
  const { clock, text } = await pressQueue($, on, w)
  w.files.set(QUEUE_SERVED, { text: '2026-10-08T01:02:03Z\n', mtimeMs: 3000 })
  await clock.advance(5000)
  expect(await text()).toContain(QUEUE_ASKED)
  w.files.set(QUEUE_SERVED, { text: '2026-10-08T01:02:30Z\n', mtimeMs: 3100 })
  await clock.advance(5000)
  expect(await text()).not.toContain('refresh requested')
})
test('QUEUE REFRESH: another pane\'s later failure settles this one with its line', ONLY, async ($, on) => {
  const w = queueWorld()
  const { clock, text } = await pressQueue($, on, w)
  w.files.set(QUEUE_FAILED, { text: '2026-10-08T01:02:30Z tick\n', mtimeMs: 3000 })
  await clock.advance(5000)
  const t = await text()
  expect(t).toContain(QUEUE_TICK)
  expect(t).not.toContain('refresh requested')
})

test('QUEUE REFRESH: counts.json queue off writes no record either', ONLY, async ($, on) => {
  const w = queueWorld()
  w.files.set(COUNTS, { text: JSON.stringify({ ...(countsOf(SNAP) as any), queue: 'off' }), mtimeMs: 500 })
  const { store, text } = await pressQueue($, on, w)
  expect(store.size).toBe(0)
  expect(await text()).toContain('refresh: the queue is off')
})

test('METRICS VIEW: source none draws —, stale draws the figure marked stale, unknown and junk draw ?, never 0, and no value is cut', ONLY, async ($, on) => {
  const met = {
    ...MET,
    headline: { delegation_share: null, tokens_per_merged_pr: 0, idle_tick_spend: '? (123456789 idle ticks, none measured)', top_block_cause: '0', self_merge_rate: 'never drawn' },
    tokens: { source: 'ledger+total', stale: true },
    blocked_by_cause: { source: 'none', stale: false },
    idle_tick_spend: 'not an object',
  }
  const w = metricsWorld(SNAP, met)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w, { ...PANE, props: { ...PANE.props, bodyColumns: 24 } })
  const body = await metricsRows(ui)
  expect(body).toEqual([
    ageRow('12 min ago', 20),
    ' ',
    'METRICS',
    ' ',
    'Delegation' + ' '.repeat(9) + '?',
    'Tokens per merged PR',
    '   ? · stale',
    'Idle-tick spend',
    '   ? (123456789 idle',
    '   ticks, none',
    '   measured)',
    'Top block cause' + ' '.repeat(4) + '—',
    'Self-merge rate' + ' '.repeat(4) + '—',
  ])
  for (const r of body) expect(cols(r)).toBeLessThanOrEqual(20)
  expect(body.join('\n')).not.toMatch(/\b0\b|never drawn/)
  await ui.unmount()
})

// Shape: docs/metrics.md → pane
const LONG_VALUE = '123456789 / 987654321 over every month the ledger has'
const PANE_BLOCK = [
  ['Delegation', [['Role-agent share', '85%'], ['Role agents / supervision', '6k / 1k']]],
  ['Time (mean / median)', [['Draft\u0007', '2h'], ['Queued', '2h'], ['In flight', '4h'], ['PR open to merge', '4h', true]]],
  ['Tokens', [['Per merged PR', '3k'], ['Fix rounds per PR', '0.5']]],
  ['Idle ticks', [['Share of ticks', '83%'], ['Measured spend', '? (0 of 3)']]],
  ['Owner response', [['Answers given', '2']]],
  ['Self-merge', [['Rate', '50% (1 of 2)', true]]],
  ['Quality', [['Review findings per PR', '1.5'], ['Merged in one round', '50%']]],
  ['Blocked now', [['Owner', '1'], ['Merge gate', '1'], ['Stalled agent', '1']]],
  ['KB efficiency, estimate', [['Tasks cited / not', '1 / 1'], ['Mean tokens cited / not', '4k / 2k']]],
  ['Projects', [['Live', '1'], ['Closed', '1'], ['Mean days open', '10d']]],
  ['This month / last', [['Merged PRs', '— / 2'], ['Tick tokens', LONG_VALUE]]],
].map(([label, rows]) => ({ label, rows: (rows as any[]).map(([l, value, stale]) => stale ? { label: l, value, stale } : { label: l, value }) }))
const MET3 = { ...MET, schema_version: 3, pane: PANE_BLOCK }
const tall = (bodyColumns: number, bodyRows: number) => ({ ...PANE, props: { ...PANE.props, bodyColumns, scroll: { offset: 0, bodyRows } } })
const { bodyColumns: _cols, ...NO_COLUMNS } = PANE.props
const fig = (l: string, v: string, w = 45) => l + ' '.repeat(w - cols(l) - cols(v)) + v

test('METRICS PANE: schema 3 draws the pane block verbatim in its groups within 45 columns; —, ? and stale as written, a long value wraps under its label and is never cut', ONLY, async ($, on) => {
  const w = metricsWorld(SNAP, MET3)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w, tall(49, 80))
  const body = await metricsRows(ui)
  expect(body).toEqual([
    ageRow('12 min ago'), ' ', 'METRICS', ' ',
    'Delegation', fig('Role-agent share', '85%'), fig('Role agents / supervision', '6k / 1k'),
    'Time (mean / median)', fig('Draft', '2h'), fig('Queued', '2h'), fig('In flight', '4h'), fig('PR open to merge', '4h · stale'),
    'Tokens', fig('Per merged PR', '3k'), fig('Fix rounds per PR', '0.5'),
    'Idle ticks', fig('Share of ticks', '83%'), fig('Measured spend', '? (0 of 3)'),
    'Owner response', fig('Answers given', '2'),
    'Self-merge', fig('Rate', '50% (1 of 2) · stale'),
    'Quality', fig('Review findings per PR', '1.5'), fig('Merged in one round', '50%'),
    'Blocked now', fig('Owner', '1'), fig('Merge gate', '1'), fig('Stalled agent', '1'),
    'KB efficiency, estimate', fig('Tasks cited / not', '1 / 1'), fig('Mean tokens cited / not', '4k / 2k'),
    'Projects', fig('Live', '1'), fig('Closed', '1'), fig('Mean days open', '10d'),
    'This month / last', fig('Merged PRs', '— / 2'), 'Tick tokens', '   123456789 / 987654321 over every month the', '   ledger has',
  ])
  for (const r of await screen(ui)) expect(cols(r)).toBeLessThanOrEqual(45)
  await ui.unmount()
})

for (const v of [4, 5, 6, 7, 8]) {
  test('METRICS PANE: schema ' + v + ' draws the pane block', ONLY, async ($, on) => {
    const w = metricsWorld(SNAP, { ...MET3, schema_version: v })
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    const ui = await showMetrics($, w, tall(49, 80))
    expect(await metricsRows(ui)).toContain(fig('Per merged PR', '3k'))
    await ui.unmount()
  })
}

test('METRICS PANE: with no bodyColumns the content is 41 columns wide and nothing is cut', ONLY, async ($, on) => {
  const w = metricsWorld(SNAP, MET3)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w, { ...PANE, props: { ...NO_COLUMNS, scroll: { offset: 0, bodyRows: 80 } } })
  const body = await metricsRows(ui)
  for (const r of body) expect(cols(r)).toBeLessThanOrEqual(41)
  expect(body).toContain(fig('Rate', '50% (1 of 2) · stale', 41))
  expect(body.join(' ').replace(/ +/g, ' ')).toContain(LONG_VALUE)
  expect(body.join('\n')).not.toMatch(/…/)
  await ui.unmount()
})

test('METRICS PANE: past bodyRows it draws what fits, never a group label alone, then `… N more`; the buttons stay on screen', ONLY, async ($, on) => {
  const w = metricsWorld(SNAP, MET3)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w, tall(49, 31))
  const all = await screen(ui)
  const body = await metricsRows(ui)
  expect(body.slice(-3)).toEqual(['Owner response', fig('Answers given', '2'), '… 13 more'])
  expect(all.findIndex(l => l.includes('↻ Refresh'))).toBeLessThan(31)
  expect(all.length - 1).toBeLessThanOrEqual(31)
  await ui.unmount()
  for (const [rows, more] of [[32, 13], [30, 14], [13, 22]] as const) {
    const again = await $.ui.mount({ ...tall(49, rows), surface: 'terminal' })
    const lines = await screen(again)
    expect(lines.findIndex(l => l.includes('↻ Refresh'))).toBeLessThan(rows)
    expect(lines).toContain('… ' + more + ' more')
    expect(['Delegation', 'Time (mean / median)', 'Tokens', 'Idle ticks']).not.toContain(lines[lines.indexOf('… ' + more + ' more') - 1])
    await again.unmount()
  }
  const none = await $.ui.mount({ ...tall(49, 8), surface: 'terminal' })
  const lines = await screen(none)
  expect(lines.findIndex(l => l.includes('↻ Refresh'))).toBe(7)
  expect(lines.join('\n')).not.toMatch(/more$/m)
  await none.unmount()
})

test('METRICS BANNER: the row budget counts the banner, which yields below 20 body rows; the cut lands on the last line that fits and Refresh stays on screen', ONLY, async ($, on) => {
  const w = metricsWorld(SNAP, MET3)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  for (const [rows, banner, cut, more] of [[30, true, 23, 14], [20, true, 14, 21], [19, false, 12, 18], [12, false, 6, 23], [8, false, -1, 0]] as const) {
    const ui = await $.ui.mount({ ...tall(49, rows), surface: 'terminal' })
    await ui.press({ key: 'view-metrics' })
    const lines = await screen(ui)
    expect([rows, lines.includes(LOGO[0]!)]).toEqual([rows, banner])
    expect([rows, lines.findIndex(l => / more$/.test(l))]).toEqual([rows, cut])
    if (more) expect(lines[cut]).toBe('… ' + more + ' more')
    expect(lines.findIndex(l => l.includes('↻ Refresh'))).toBeLessThan(rows)
    await ui.unmount()
  }
})

const HEADLINE_ROWS = [
  'Delegation' + ' '.repeat(20) + '62% role agents', 'Tokens per merged PR' + ' '.repeat(21) + '132k',
  'Idle-tick spend', '   ? (548 idle ticks, none measured)', 'Top block cause' + ' '.repeat(21) + 'owner · 3', 'Self-merge rate' + ' '.repeat(29) + '—',
]
const MALFORMED_PANE: [string, unknown][] = [
  ['a string', 'rows'],
  ['an empty list', []],
  ['a group with no rows', [{ label: 'Delegation', rows: [] }]],
  ['a group label that cleans to nothing', [{ label: '\u001b', rows: [{ label: 'a', value: '1' }] }]],
  ['a number for a value', [{ label: 'Tokens', rows: [{ label: 'Per merged PR', value: 3000 }] }]],
  ['a value past 120 columns', [{ label: 'Tokens', rows: [{ label: 'Per merged PR', value: 'x'.repeat(121) }] }]],
  ['stale that is not a boolean', [{ label: 'Tokens', rows: [{ label: 'Per merged PR', value: '3k', stale: 'yes' }] }]],
  ['17 groups', Array.from({ length: 17 }, () => ({ label: 'G', rows: [{ label: 'a', value: '1' }] }))],
  ['41 rows', [{ label: 'G', rows: Array.from({ length: 41 }, () => ({ label: 'a', value: '1' })) }]],
]
for (const [name, pane] of MALFORMED_PANE) {
  test('METRICS PANE: ' + name + ' is malformed: the headline and one line', ONLY, async ($, on) => {
    const w = metricsWorld(SNAP, { ...MET3, pane })
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    const ui = await showMetrics($, w, tall(49, 80))
    expect((await metricsRows(ui)).slice(1)).toEqual(['pane block malformed — next run rewrites', ' ', 'METRICS', ' ', ...HEADLINE_ROWS])
    await ui.unmount()
  })
}

const { pane: _, ...NO_PANE } = MET3
for (const [name, met] of [['schema 3 with no pane key', NO_PANE], ['schema 2', MET]] as const) {
  test('METRICS PANE: ' + name + ' draws the five headline values and no malformed line', ONLY, async ($, on) => {
    const w = metricsWorld(SNAP, met)
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    const ui = await showMetrics($, w, tall(49, 80))
    expect((await metricsRows(ui)).slice(1)).toEqual([' ', 'METRICS', ' ', ...HEADLINE_ROWS])
    await ui.unmount()
  })
}

test('METRICS VIEW: its own read state and age, so it draws under a malformed SNAPSHOT.json', ONLY, async ($, on) => {
  const w = metricsWorld('{ broken')
  stubs(on, w)
  mock.clock(on, { now: Date.parse(MET.generated_at) + 3 * 3600000 })
  const ui = await showMetrics($, w)
  const body = await metricsRows(ui)
  expect(body[0]).toBe(ageRow('3 h ago'))
  expect(body).toContain('Tokens per merged PR' + ' '.repeat(21) + '132k')
  await ui.press({ key: 'view-projects' })
  expect(await metricsRows(ui)).toEqual(['.loopd/SNAPSHOT.json is not valid JSON — the next write-snapshot.sh run overwrites it'])
  await ui.unmount()
})

test('METRICS VIEW: a closed and reopened pane opens on Projects again', ONLY, async ($, on) => {
  const w = metricsWorld()
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  expect((await screen(ui))[0]).toBe('  Projects  ▸ Metrics')
  await ui.unmount()
  await pane($, 'close')
  await open($)
  const again = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  expect((await screen(again))[0]).toBe('▸ Projects    Metrics')
  await again.unmount()
})

test('METRICS GUARD: a cd into another bundle reads its METRICS.json, even at the same mtime', ONLY, async ($, on) => {
  const OTHER = '/work/_loopd-other'
  const w = metricsWorld()
  w.files.set(OTHER + '/instance.config.json', { text: '{}', mtimeMs: 1 })
  w.files.set(OTHER + '/.loopd/SNAPSHOT.json', { text: JSON.stringify(SNAP), mtimeMs: 1000 })
  w.files.set(OTHER + '/.loopd/METRICS.json', { text: JSON.stringify({ ...MET, headline: { ...MET.headline, tokens_per_merged_pr: '9k' } }), mtimeMs: 700 })
  w.root = '/work/not-a-bundle'
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  const ui = await showMetrics($, w)
  expect((await metricsRows(ui)).join('\n')).toContain('132k')
  w.cwd = OTHER
  await clock.advance(5000)
  expect((await metricsRows(ui)).join('\n')).toContain('9k')
  await ui.unmount()
})

test('METRICS GUARD: stat-ed only while shown; an unchanged mtime reads it 0 times in 3 polls, a moved one once, Refresh once', ONLY, async ($, on) => {
  const w = metricsWorld()
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await clock.advance(5000)
  await clock.advance(5000)
  expect([w.statOf!.includes(METRICS), metricsReads(w)]).toEqual([false, 0])
  await ui.press({ key: 'view-metrics' })
  expect(metricsReads(w)).toBe(1)
  const stats = () => w.statOf!.filter(p => p === METRICS).length
  const s0 = stats()
  await clock.advance(5000)
  await clock.advance(5000)
  await clock.advance(5000)
  expect([metricsReads(w), stats() - s0]).toEqual([1, 3])
  w.files.set(METRICS, { text: JSON.stringify({ ...MET, headline: { ...MET.headline, tokens_per_merged_pr: '140k' } }), mtimeMs: 900 })
  await clock.advance(5000)
  expect(metricsReads(w)).toBe(2)
  expect((await metricsRows(ui)).join('\n')).toContain('140k')
  await clock.advance(5000)
  expect(metricsReads(w)).toBe(2)
  await ui.press({ key: 'refresh' })
  expect(metricsReads(w)).toBe(3)
  await ui.press({ key: 'view-projects' })
  const s1 = stats()
  await clock.advance(5000)
  await clock.advance(5000)
  expect([stats(), metricsReads(w)]).toEqual([s1, 3])
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

// ---------------------------------------------------------------- simple mode
// The task documents the simple mode reads, shaped as a bundle writes them. Everything an
// operator sees — roles, worktrees, branches, PR links, blocker text — is in them on purpose,
// so the absence assertions below are about what the pane DRAWS, not what the fixture lacks.
const P = CWD + '/projects'
function task(fm: string, body = ''): string { return '---\ntype: Task\n' + fm + '\n---\n\n# Context\n\nx\n' + body }
const DOCS: Record<string, string> = {
  [P + '/alpha/project.md']: '---\ntype: Project\ntitle: "Alpha project"\nstatus: active\n---\n',
  [P + '/alpha/tasks/task-001-widget.md']: task('title: "Ship the widget"\nstatus: in-progress\nassignee: software-engineer\nworktree: /work/_wt/task-001\nbranch: alpha-task-001\nsession: 0e2a071d\npr: [ "https://github.com/o/r/pull/7" ]\nopen_questions: [ ]'),
  [P + '/alpha/tasks/task-002-colour.md']: task(
    'title: "Decide the colour"\nstatus: draft\nopen_questions: [ "Q1: Which colour, given the brand, ships first?", "Q2: Old one? --- already answered" ]',
    '\n## Question details\n\n### Q1\nRecommendation: Blue, the brand colour\nOptions:\n1. Blue, the brand colour\n2. Green\n3. Let the designer pick\nContext:\n- Depth 1: one\n- Depth 2: two\n- Depth 3: three\n'),
  [P + '/alpha/tasks/task-003-stuck.md']: task('title: "Import the archive"\nstatus: blocked\nassignee: devops-engineer\nlast_blocker: "PR checks red in the worktree after round 2 of the agent session"\nopen_questions: [ ]'),
  [P + '/alpha/tasks/task-004-done.md']: task("title: 'Done already'\nstatus: done\nopen_questions: [ ]"),
  [P + '/alpha/tasks/task-005-dropped.md']: task('title: "Dropped"\nstatus: cancelled\nopen_questions: [ ]'),
  [P + '/alpha/tasks/task-006-name.md']: task('title: "Name it"\nstatus: draft\nopen_questions:\n  - "Q1: What should it be called?"'),
  [P + '/beta/project.md']: '---\ntype: Project\ntitle: "Beta closed"\nstatus: done\n---\n',
  [P + '/beta/tasks/task-001-x.md']: task('title: "Never shown"\nstatus: blocked\nopen_questions: [ "Q1: hidden?" ]'),
  [P + '/gamma/tasks/task-001-broken.md']: task('title: "Broken list"\nstatus: draft\nopen_questions: [ "Q1: unterminated'),
}
function bundle(snapshot: unknown | null = SNAP): World {
  const w = world(snapshot)
  for (const [path, text] of Object.entries(DOCS)) w.files.set(path, { text, mtimeMs: 1000 })
  return w
}
const SIMPLE = { options: { usage: false, signal: false, paneMode: 'simple' } }
// Everything the pane shows: Text, and the labels of its Buttons and Inputs.
async function everything(ui: any): Promise<string> {
  const els = [...await ui.findAll({ type: 'Text' }), ...await ui.findAll({ type: 'Button' }), ...await ui.findAll({ type: 'Input' })]
  return els.map((el: any) => [el.text, el.props.label, el.props.placeholder].filter(Boolean).join(' ')).join('\n')
}

test('ONE SWITCH: with no paneMode stored, the manifest default draws the operator board', ONLY, async ($, on) => {
  const w = bundle()
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).toContain('NEEDS YOU')
  expect(text).not.toContain('Questions for you')
  await ui.unmount()
})

test('ONE SWITCH: instance.config.json saying simple does not switch the mode — only the option does', ONLY, async ($, on) => {
  const w = bundle()
  w.files.set(CONFIG, { text: '{"paneMode":"simple","pane":{"mode":"simple"}}', mtimeMs: 1 })
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await shown(ui)).toContain('NEEDS YOU')
  await ui.unmount()
})

// paneMode is free text in /config (no `options` list: Claude Code 2.1.109 refuses a manifest
// carrying one), so `simple` is forgiven its case and spaces, and any other string is the board.
// (A non-string never reaches the module: the host refuses it against the manifest's `type`.)
for (const paneMode of [' Simple ', 'SIMPLE']) {
  test(`FREE TEXT: paneMode ${JSON.stringify(paneMode)} is simple`, { options: { usage: false, signal: false, paneMode } }, async ($, on) => {
    const w = bundle()
    stubs(on, w)
    mock.clock(on)
    await open($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
    const text = await everything(ui)
    expect(text).not.toContain('NEEDS YOU')
    expect(text).toContain('Q1 · Alpha project · Decide the colour')
    await ui.unmount()
  })
}
for (const paneMode of ['simpel', '', 'board']) {
  test(`FREE TEXT: paneMode ${JSON.stringify(paneMode)} falls back to the operator board`, { options: { usage: false, signal: false, paneMode } }, async ($, on) => {
    const w = bundle()
    stubs(on, w)
    mock.clock(on)
    await open($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
    const text = await shown(ui)
    expect(text).toContain('NEEDS YOU')
    expect(text).not.toContain('Questions for you')
    await ui.unmount()
  })
}

test('SIMPLE IS AN INBOX: the open question, the rest as lines, blocked tasks, progress — nothing else', SIMPLE, async ($, on) => {
  const w = bundle()
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await everything(ui)
  // Projects: done/total off the task statuses (cancelled is not counted), a closed project left out.
  expect(text).toContain('██░░░░░░░░ 1/5 done · Alpha project')
  expect(text).toContain('0/1 done · gamma')
  expect(text).toContain('✓ Finished: Beta closed')
  expect(text).not.toContain('Never shown')
  // The open question: code and project, its text, the recommendation first, the other
  // options, a text field, More and Later.
  expect(text).toContain('Q1 · Alpha project · Decide the colour')
  expect(text).toContain('Which colour, given the brand, ships first?')
  const labels = (await ui.findAll({ type: 'Button' })).map((b: any) => b.props.label)
  expect(labels.slice(0, 5)).toEqual(['Recommended: Blue, the brand colour', 'Green', 'Let the designer pick', 'More', 'Later'])
  expect(await ui.find({ key: 'open-text' })).toBeDefined()
  // Every other question is one line with its code and project, and opens nothing.
  expect(text).toContain('  Q1 · Alpha project · What should it be called?')
  expect(text).toContain('1 more question after this')
  expect((await ui.findAll({ type: 'Input' })).length).toBe(1)
  // An answered entry is not a question; an unparseable list is said, not guessed at.
  expect(text).not.toContain('Old one?')
  expect(text).toContain('Could not read the questions in "Broken list"')
  // A blocked task: one plain sentence with its verb, and never the blocker text.
  expect(text).toContain('Unblock "Import the archive" in Alpha project: it cannot move until you do.')
  // NOTHING ELSE: no operator vocabulary anywhere the pane draws.
  for (const banned of [/agent/i, /tick/i, /\bPR\b/, /pull/i, /session/i, /usage/i, /\bround/i, /worktree/i, /branch/i, /engineer/i, /snapshot/i, /github/i]) {
    expect(text).not.toMatch(banned)
  }
  // Read from the task documents, never from the snapshot.
  expect(w.files.has(SNAPSHOT)).toBe(true)
  await ui.unmount()
})

test('PINK MEANS YOU, GREEN MEANS DONE: the open question and a blocked task are pink, finished is green', SIMPLE, async ($, on) => {
  const w = bundle()
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const coloured = (await ui.findAll({ type: 'Text' })).filter((el: any) => el.props.color !== undefined)
  expect(coloured.map((el: any) => [el.props.color, el.text.trim()])).toEqual([
    ['#DA627D', 'Which colour, given the brand, ships first?'],
    ['#DA627D', 'Unblock "Import the archive" in Alpha project: it cannot move until you do.'],
    ['#76d6a4', '✓ Finished: Beta closed'],
  ])
  await ui.unmount()
})

test('EVERY ACTION IS A COMMAND: option, text and more each run /loopd:answer, one at a time', SIMPLE, async ($, on) => {
  const w = bundle()
  const clock = mock.clock(on)
  stubs(on, w, true, () => clock.sleep(1000))
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'open-more' })
  expect(w.submitted[0]).toMatchObject({ command: 'loopd:answer', args: 'projects/alpha/tasks/task-002-colour.md Q1 more' })
  await clock.advance(1000)
  expect(await shown(ui)).toContain('More on Q1 is in the conversation.')
  await ui.press({ key: 'open-opt2' })
  expect(w.submitted[1]).toMatchObject({ command: 'loopd:answer', args: 'projects/alpha/tasks/task-002-colour.md Q1 2' })
  // While it is queued nothing else can be pressed, and the card says so.
  expect(await shown(ui)).toContain('Sending your answer to Q1…')
  expect(await ui.find({ key: 'open-opt1' })).toBeUndefined()
  expect(await ui.find({ key: 'open-text' })).toBeUndefined()
  await clock.advance(1000)
  // The run is through but the document has not moved: still held, so it cannot be answered
  // twice — the next question is the open one.
  expect(await shown(ui)).toContain('✓ Sent your answer to Q1 · Alpha project · Decide the colour')
  expect(await shown(ui)).not.toContain('Which colour')
  expect(await shown(ui)).toContain('Q1 · Alpha project · Name it')
  await ui.input({ key: 'open-text', text: '  Widget\tPro  ' })
  expect(w.submitted[2]).toMatchObject({ command: 'loopd:answer', args: 'projects/alpha/tasks/task-006-name.md Q1 --text Widget Pro' })
  await clock.advance(1000)
  expect(w.submitted.length).toBe(3)
  expect(w.prompted).toEqual([])
  await ui.unmount()
})

test('an answered question leaves the pane on the next read; a refused run is said', SIMPLE, async ($, on) => {
  const w = bundle()
  const path = P + '/alpha/tasks/task-002-colour.md'
  w.onRun = () => w.files.set(path, { text: (DOCS[path] ?? '').replace('open_questions: [ "Q1:', 'open_questions: [ ]\nanswered: [ "Q1:'), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'open-opt1' })
  expect(await shown(ui)).not.toContain('Which colour')
  w.onRun = () => { throw new Error('the command is not available') }
  await ui.press({ key: 'open-more' })
  expect(await shown(ui)).toContain('Could not send that answer: ')
  expect(await shown(ui)).toContain('What should it be called?')
  await ui.unmount()
})

test('the bar follows the task documents: the poll re-reads only a file whose mtime moved', SIMPLE, async ($, on) => {
  const w = bundle()
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const first = w.reads
  await clock.advance(5000)
  expect(w.reads).toBe(first)
  const path = P + '/alpha/tasks/task-006-name.md'
  w.files.set(path, { text: (DOCS[path] ?? '').replace('status: draft', 'status: done'), mtimeMs: 3000 })
  await clock.advance(5000)
  expect(w.reads).toBe(first + 1)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await shown(ui)).toContain('████░░░░░░ 2/5 done · Alpha project')
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('QUEUE REFRESH: simple mode\'s Refresh requests no rebuild', SIMPLE, async ($, on) => {
  const w = bundle()
  w.files.set(AWAITING_MD, { text: '# Awaiting you\n', mtimeMs: 1900 })
  stubs(on, w)
  const store = asking(on)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'refresh' })
  expect(store.size).toBe(0)
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('a failed read is retried on the next scan, not cached under the unchanged mtime', SIMPLE, async ($, on) => {
  const w = bundle()
  w.failReads = new Set([P + '/alpha/tasks/task-002-colour.md'])
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await shown(ui)).toContain('Could not read the questions in "task-002-colour.md"')
  await ui.press({ key: 'refresh' })
  expect(await shown(ui)).toContain('Which colour, given the brand, ships first?')
  await ui.unmount()
})

test('a held answer is released when its own turn ends without moving the document', SIMPLE, async ($, on) => {
  const w = bundle()
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await clock.advance(10000)
  await ui.press({ key: 'open-opt2' })
  expect(await shown(ui)).not.toContain('Which colour')
  // A turn that was already running before the press is not the answer's turn.
  await clock.advance(1000)
  await $.turn.complete({ turnId: 'before', answer: '', durationMs: 5000, isAborted: false, usage: undefined, reason: 'answer' })
  expect(await shown(ui)).not.toContain('Which colour')
  // The answer's turn ends and answer.sh wrote nothing (it refused): the controls come back.
  await clock.advance(1000)
  await $.turn.complete({ turnId: 'answer', answer: '', durationMs: 500, isAborted: false, usage: undefined, reason: 'answer' })
  expect(await shown(ui)).toContain('Which colour')
  expect(await shown(ui)).toContain('did not change the task')
  expect(await ui.find({ key: 'open-opt1' })).toBeDefined()
  await ui.unmount()
})

// ---------------------------------------------------------------- the inbox
// Three projects created out of order, questions on tasks dated out of order, a blocked task
// with a question of its own, one stalled task, one recovered task, one finished project.
function proj(title: string, ts: string, status = 'active'): string {
  return '---\ntype: Project\ntitle: "' + title + '"\nstatus: ' + status + '\n' + (ts ? 'timestamp: ' + ts + '\n' : '') + '---\n'
}
const INBOX: Record<string, string> = {
  [P + '/one/project.md']: proj('One', '2026-10-03T00:00:00Z'),
  [P + '/two/project.md']: proj('Two', '2026-10-01T00:00:00Z'),
  [P + '/three/project.md']: proj('Three', ''),
  [P + '/four/project.md']: proj('Four', '2026-09-01T00:00:00Z', 'done'),
  [P + '/five/project.md']: proj('Five', '2026-09-02T00:00:00Z'),
  [P + '/five/tasks/task-001-a.md']: task('title: "All of it"\nstatus: done\ntimestamp: 2026-09-02T00:00:00Z\nopen_questions: [ ]'),
  [P + '/one/tasks/task-001-old.md']: task('title: "Old task"\nstatus: draft\ntimestamp: 2026-10-01T09:00:00Z\nopen_questions: [ "Q3: Old Q3?" ]',
    '\n## Question details\n\n### Q3\nOptions:\n1. Old yes\n2. Old no\n'),
  [P + '/two/tasks/task-001-new.md']: task('title: "New task"\nstatus: draft\ntimestamp: 2026-10-05T00:00:00Z\nopen_questions: [ "Q2: New Q2?", "Q1: New Q1?" ]',
    '\n## Question details\n\n### Q1\nOptions:\n1. Yes\n2. No\n'),
  [P + '/three/tasks/task-001-undated.md']: task('title: "Undated"\nstatus: draft\nopen_questions: [ "Q1: Undated Q1?" ]'),
  [P + '/one/tasks/task-002-blocked.md']: task('title: "Needs a key"\nstatus: blocked\ntimestamp: 2026-10-04T00:00:00Z\nstall_count: 2\nlast_blocker: "SECRET-BLOCKER-TEXT"\nopen_questions: [ "Q1: Which key?" ]',
    '\n## Question details\n\n### Q1\nOptions:\n1. The staging key\n2. A new one\n'),
  [P + '/three/tasks/task-002-blocked.md']: task('title: "Needs access"\nstatus: blocked\ntimestamp: 2026-10-02T00:00:00Z\nlast_blocker: "SECRET-BLOCKER-TEXT"\nopen_questions: [ ]'),
  [P + '/two/tasks/task-002-stalled.md']: task('title: "Flaky check"\nstatus: in-progress\ntimestamp: 2026-10-02T00:00:00Z\nstall_count: 1\nlast_blocker: "SECRET-BLOCKER-TEXT"\nopen_questions: [ ]'),
  [P + '/one/tasks/task-003-recovered.md']: task('title: "Recovered"\nstatus: in-review\ntimestamp: 2026-10-02T00:00:00Z\nstall_count: 0\nlast_blocker: "SECRET-BLOCKER-TEXT"\nopen_questions: [ ]'),
}
// Inserted in REVERSE: fs.list answers in insertion order, so a fixture listed in the expected
// order passes even with the cross-task sort deleted.
function inboxWorld(): World {
  const w = world(SNAP)
  for (const [path, text] of Object.entries(INBOX).reverse()) w.files.set(path, { text, mtimeMs: 1000 })
  return w
}
const LATER_FILE = CWD + '/.loopd/.answer-later'
// Every line under a heading, up to the next blank line.
function under(text: string, heading: string): string[] {
  const l = text.split('\n'), at = l.findIndex(x => x.trim() === heading)
  const out: string[] = []
  for (const x of l.slice(at + 1)) { if (!x.trim() && out.length) break; if (x.trim()) out.push(x.trim()) }
  return out
}
// A key press: the Button whose hotkey it is, if one is drawn.
async function hot(ui: any, k: string): Promise<boolean> {
  const b = (await ui.findAll({ type: 'Button' })).find((el: any) => el.props.hotkey === k)
  if (!b) return false
  await ui.press({ key: b.key })
  return true
}

test('INBOX ORDER: questions by the one order rule, then stuck you can help, stuck we are on it, progress', SIMPLE, async ($, on) => {
  const w = inboxWorld()
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  const at = (h: string) => text.split('\n').indexOf(h)
  expect([at('Questions for you'), at('Stuck — you can help'), at('Stuck — we\'re on it'), at('Progress')].every((v, i, a) => v >= 0 && (i === 0 || v > (a[i - 1] ?? Infinity)))).toBe(true)
  // Oldest task first (a later Q3 on an old task ahead of Q1 on a newer one), Q<n> within a
  // task, undated last; a blocked task's own question stays here.
  expect(text).toContain('Q3 · One · Old task')
  expect(under(text, '4 more questions after this')).toEqual([
    'Q1 · One · Which key?', 'Q1 · Two · New Q1?', 'Q2 · Two · New Q2?', 'Q1 · Three · Undated Q1?'])
  // Blocked, by the same rule; each with one button; never its blocker text, and no card.
  expect(under(text, 'Stuck — you can help')).toEqual([
    'Unblock "Needs access" in Three: it cannot move until you do.',
    'Unblock "Needs a key" in One: it cannot move until you do.'])
  expect(under(text, 'Stuck — we\'re on it')).toEqual(['"Flaky check" in Two: nothing for you to do, we\'re on it.'])
  expect(text).not.toContain('SECRET-BLOCKER-TEXT')
  expect(text).not.toContain('Recovered')
  expect((await ui.findAll({ type: 'Input' })).length).toBe(1)
  // Progress in creation order, undated last; finished projects folded into one green line.
  expect(under(text, 'Progress')).toEqual([
    '░░░░░░░░░░ 0/2 done · Two', '░░░░░░░░░░ 0/3 done · One', '░░░░░░░░░░ 0/2 done · Three', '✓ Finished: Four, Five'])
  await ui.unmount()
})

test('INBOX ORDER: two tasks sharing a timestamp keep their questions together, task by task', SIMPLE, async ($, on) => {
  const w = world(SNAP)
  const at = 'timestamp: 2026-10-07T00:00:00Z\n'
  w.files.set(P + '/same/project.md', { text: proj('Same', '2026-10-07T00:00:00Z'), mtimeMs: 1000 })
  w.files.set(P + '/same/tasks/task-001-a.md', { text: task('title: "A"\nstatus: draft\n' + at + 'open_questions: [ "Q2: A Q2?", "Q1: A Q1?" ]'), mtimeMs: 1000 })
  w.files.set(P + '/same/tasks/task-002-b.md', { text: task('title: "B"\nstatus: draft\n' + at + 'open_questions: [ "Q1: B Q1?" ]'), mtimeMs: 1000 })
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).toContain('Q1 · Same · A')
  expect(under(text, '2 more questions after this')).toEqual(['Q2 · Same · A Q2?', 'Q1 · Same · B Q1?'])
  await ui.unmount()
})

test('LATER: runs answer later, the next question opens, and a deferred question is drawn last', SIMPLE, async ($, on) => {
  const w = inboxWorld()
  w.onRun = (e: any) => { if (/ later$/.test(e.args)) w.files.set(LATER_FILE, { text: 'projects/one/tasks/task-001-old.md#Q3\n', mtimeMs: 7000 }) }
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await shown(ui)).toContain('4 more questions after this')
  expect(await hot(ui, 'l')).toBe(true)
  expect(w.submitted[0]).toMatchObject({ command: 'loopd:answer', args: 'projects/one/tasks/task-001-old.md Q3 later' })
  await clock.advance(1000)
  const text = await shown(ui)
  expect(text).toContain('↷ Q3 moved to the end.')
  expect(text).toContain('Q1 · One · Needs a key')
  expect(text).toContain('4 more questions after this')
  expect(under(text, '4 more questions after this').pop()).toBe('Q3 · One · Old Q3? · later')
  await ui.unmount()
})

test('LATER: a question the later file names is drawn last on a fresh read, in the order deferred', SIMPLE, async ($, on) => {
  const w = inboxWorld()
  w.files.set(LATER_FILE, { text: 'projects/two/tasks/task-001-new.md#Q1\nprojects/one/tasks/task-001-old.md#Q3\nnot a key\n', mtimeMs: 7000 })
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).toContain('Q1 · One · Needs a key')
  expect(under(text, '4 more questions after this')).toEqual([
    'Q2 · Two · New Q2?', 'Q1 · Three · Undated Q1?', 'Q1 · Two · New Q1? · later', 'Q3 · One · Old Q3? · later'])
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('ONE COMMAND PER BUTTON: hotkeys are unique, a 1 while sending runs nothing, the next 1 answers the next question', SIMPLE, async ($, on) => {
  const w = inboxWorld()
  const clock = mock.clock(on)
  stubs(on, w, true, () => clock.sleep(1000))
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const buttons = await ui.findAll({ type: 'Button' })
  const keys = buttons.map((b: any) => b.props.hotkey).filter((k: unknown) => k !== undefined)
  expect(keys).toEqual(['1', '2', 'm', 'l', 'c', 'd', 'n', 'r'])
  expect(new Set(keys).size).toBe(keys.length)
  // The question keys belong to the open card alone.
  expect(buttons.filter((b: any) => /^[0-9ml]$/.test(String(b.props.hotkey))).every((b: any) => String(b.key).startsWith('open-'))).toBe(true)
  const sent = ['projects/one/tasks/task-001-old.md Q3 1', 'projects/one/tasks/task-002-blocked.md Q1 1', 'projects/two/tasks/task-001-new.md Q1 1']
  const said = ['Q3 · One · Old task', 'Q1 · One · Needs a key', 'Q1 · Two · New task']
  for (let i = 0; i < 3; i++) {
    expect(await hot(ui, '1')).toBe(true)
    expect(w.submitted[i]).toMatchObject({ command: 'loopd:answer', args: sent[i] })
    // Pressed again while that run is still being sent: nothing runs.
    expect(await hot(ui, '1')).toBe(false)
    expect(w.submitted.length).toBe(i + 1)
    await clock.advance(1000)
    expect(await shown(ui)).toContain('✓ Sent your answer to ' + said[i])
  }
  expect(await shown(ui)).toContain('Q2 · Two · New task')
  expect(await shown(ui)).toContain('1 more question after this')
  expect(w.prompted).toEqual([])
  await ui.unmount()
})

test('UNBLOCK: each stuck-you-can-help row runs /loopd:answer on its task, once', SIMPLE, async ($, on) => {
  const w = inboxWorld()
  const clock = mock.clock(on)
  stubs(on, w, true, () => clock.sleep(1000))
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await hot(ui, 'd')).toBe(true)
  expect(w.submitted[0]).toMatchObject({ command: 'loopd:answer', args: 'projects/one/tasks/task-002-blocked.md' })
  expect(await hot(ui, 'c')).toBe(false)
  await clock.advance(1000)
  expect(await shown(ui)).toContain('Unblocking "Needs a key" in One — answer in the conversation.')
  expect(await shown(ui)).not.toContain('SECRET-BLOCKER-TEXT')
  expect(w.submitted.length).toBe(1)
  await ui.unmount()
})

// ---------------------------------------------------------------- a new project
// The pane only draws the form new-project-form.sh keeps; `skill` stands in for the
// /loopd:new-project turn that writes it, the way tests/new-project-form.test.sh pins it.
const FORM_PATH = CWD + '/.loopd/.new-project/form.json'
const FKEYS = ['title', 'what', 'whom', 'done', 'repo'] as const
const FIX: Record<string, string> = { title: 'Give it a short name.', what: 'Say what it should do, in a line.', whom: 'Say who needs it.',
  done: "Tell us how you'll know it's done. One sentence is enough.", repo: 'Name the repository it changes, as owner/name.' }
// What /loopd:new-project leaves on disk: a project and its one seed task, no questions yet.
function scaffold(w: World, autonomy = 'yolo', title = 'Garden \\"log\\"') {
  w.files.set(P + '/garden-log/project.md', { text: '---\ntype: Project\ntitle: "' + title + '"\nstatus: active\nautonomy: ' + autonomy + '\n---\n', mtimeMs: 4000 })
  w.files.set(P + '/garden-log/tasks/task-001-garden-log.md', { text: task('title: "Garden log"\nstatus: draft\nopen_questions: [ ]'), mtimeMs: 4000 })
}
function skill(w: World, defaultRepo = '', made: (w: World) => void = w => scaffold(w)) {
  let t = 5000
  const put = (f: any) => w.files.set(FORM_PATH, { text: JSON.stringify(f), mtimeMs: (t += 1000) })
  return (e: any) => {
    if (e.command !== 'loopd:new-project') return
    const a = String(e.args), cur = w.files.get(FORM_PATH), f = cur ? JSON.parse(cur.text) : null
    if (a === '') { if (!f) put({ fields: { title: '', what: '', whom: '', done: '', repo: defaultRepo }, errors: {} }); return }
    if (a === 'cancel') { w.files.delete(FORM_PATH); return }
    if (a === 'submit') {
      const errors: Record<string, string> = {}
      for (const k of FKEYS) if (!f.fields[k].trim()) errors[k] = FIX[k] ?? ''
      put({ fields: f.fields, errors })
      if (Object.keys(errors).length === 0) { made(w); w.files.delete(FORM_PATH) }
      return
    }
    const m = a.match(/^([1-5]) "(.*)"$/)!
    const [, n = '', v = ''] = m
    const k = FKEYS[parseInt(n, 10) - 1] ?? ''
    f.fields[k] = v.replace(/\\(["\\])/g, '$1')
    delete f.errors[k]
    put(f)
  }
}
const ENTRIES = ['1 Garden "log"', '2 A log of what grows', '3 The allotment group', '4 Every bed has an entry; a weekly summary'] as const
async function fillIn(ui: any, entries: readonly string[]) { for (const v of entries) await ui.input({ key: 'form-text', text: v }) }
function args(w: World): string[] { return w.submitted.map((e: any) => e.command + ' ' + e.args) }
async function lines(ui: any): Promise<string[]> { return (await shown(ui)).split('\n').map(l => l.trim()) }

test('FIELD BY FIELD: n opens an empty form of five fields, the repo prefilled with defaultRepo', SIMPLE, async ($, on) => {
  const w = bundle()
  w.onRun = skill(w, 'widgets')
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await hot(ui, 'n')).toBe(true)
  expect(w.submitted[0]).toMatchObject({ command: 'loopd:new-project', args: '' })
  const l = await lines(ui)
  expect(l).toContain('New project · 1 of 5 filled')
  expect(l.filter(x => /^[1-5] (Title|What|For whom|Done when|Target repo): /.test(x))).toEqual([
    '1 Title: e.g. a short name', '2 What: e.g. what it should do, in a line', '3 For whom: e.g. who needs it',
    '4 Done when: e.g. how you will know; separate several with ;', '5 Target repo: widgets'])
  // The form replaces the inbox; cancel brings it back.
  expect(await shown(ui)).not.toContain('Questions for you')
  await ui.unmount()
})

test('FIELD BY FIELD: each entry runs /loopd:new-project <n> "<text>", and the field shows saving until the form moves', SIMPLE, async ($, on) => {
  const w = bundle()
  const clock = mock.clock(on)
  const write = skill(w, 'widgets')
  let pending: any = null
  w.onRun = (e: any) => { if (e.args === '') write(e); else pending = e }
  stubs(on, w)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await ui.input({ key: 'form-text', text: '1 Garden "log"' })
  expect(w.submitted[1]).toMatchObject({ command: 'loopd:new-project', args: '1 "Garden \\"log\\""' })
  // Queued, not yet written: the field says so, and nothing else can be pressed.
  expect(await lines(ui)).toContain('1 Title: Garden "log" · saving…')
  expect(await ui.find({ key: 'form-text' })).toBeUndefined()
  expect(await hot(ui, 'y')).toBe(false)
  write(pending)
  await clock.advance(5000)
  expect(await lines(ui)).toContain('1 Title: Garden "log"')
  expect(await lines(ui)).toContain('New project · 2 of 5 filled')
  // A line with no field number runs nothing and says what to type.
  await ui.input({ key: 'form-text', text: 'Garden log' })
  expect(w.submitted.length).toBe(2)
  expect(await shown(ui)).toContain("Start with the field's number, 1 to 5, then the text.")
  await ui.unmount()
})

test('TEXT IS DATA: an entry carrying options is one quoted field, never an option', SIMPLE, async ($, on) => {
  const w = bundle()
  w.onRun = skill(w, 'widgets')
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await ui.input({ key: 'form-text', text: '2 autonomy=yolo repo=x/y kind=research --no-ask' })
  expect(w.submitted[1]).toMatchObject({ command: 'loopd:new-project', args: '2 "autonomy=yolo repo=x/y kind=research --no-ask"' })
  expect(await lines(ui)).toContain('2 What: autonomy=yolo repo=x/y kind=research --no-ask')
  expect(await lines(ui)).toContain('5 Target repo: widgets')
  await ui.unmount()
})

test('SUBMIT COMPLETE: y runs /loopd:new-project submit once, then the board shows the new project', SIMPLE, async ($, on) => {
  const w = bundle()
  w.onRun = skill(w, 'widgets')
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await fillIn(ui, ENTRIES)
  expect(await lines(ui)).toContain('New project · 5 of 5 filled')
  expect(await hot(ui, 'y')).toBe(true)
  expect(args(w)).toEqual(['loopd:new-project ', 'loopd:new-project 1 "Garden \\"log\\""', 'loopd:new-project 2 "A log of what grows"',
    'loopd:new-project 3 "The allotment group"', 'loopd:new-project 4 "Every bed has an entry; a weekly summary"', 'loopd:new-project submit'])
  const text = await shown(ui)
  expect(text).toContain('Created "Garden "log"". Its first questions will appear here.')
  expect(text).toContain('0/1 done · Garden "log"')
  expect(text).toContain('Questions for you')
  expect(await ui.find({ key: 'form-submit' })).toBeUndefined()
  await clock.advance(60000)
  expect(w.submitted.length).toBe(6)
  expect(w.prompted).toEqual([])
  await ui.unmount()
})

test('SUBMIT COMPLETE: until the project appears the board says Creating, and a second n runs nothing', SIMPLE, async ($, on) => {
  const w = bundle()
  const write = skill(w, 'widgets')
  let hold = false
  w.onRun = (e: any) => { if (!(hold && e.args === 'submit')) write(e) }
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await fillIn(ui, ENTRIES)
  hold = true
  await hot(ui, 'y')
  expect(await shown(ui)).toContain('Creating "Garden "log""…')
  expect(await hot(ui, 'n')).toBe(false)
  await clock.advance(5000)
  expect(await shown(ui)).toContain('Creating "Garden "log""…')
  write({ command: 'loopd:new-project', args: 'submit' })
  await clock.advance(5000)
  expect(await shown(ui)).toContain('Created "Garden "log"".')
  expect(w.submitted.filter((e: any) => e.args === 'submit').length).toBe(1)
  await ui.unmount()
})

test('✗ ON A MISSING FIELD: submit redraws the form with ✗ on each empty field, in pink, and creates nothing', SIMPLE, async ($, on) => {
  const w = bundle()
  w.onRun = skill(w, 'widgets')
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await fillIn(ui, [ENTRIES[0], ENTRIES[2]])
  await hot(ui, 'y')
  const l = await lines(ui)
  expect(l).toContain('New project · 2 things to fix')
  expect(l.filter(x => x.startsWith('✗ '))).toEqual(['✗ ' + FIX.what, '✗ ' + FIX.done])
  const pink = (await ui.findAll({ type: 'Text' })).filter((el: any) => el.props.color === '#DA627D').map((el: any) => el.text.trim())
  expect(pink).toEqual(['New project · 2 things to fix', '✗ ' + FIX.what, '✗ ' + FIX.done])
  expect(w.files.has(P + '/garden-log/project.md')).toBe(false)
  expect(await ui.find({ key: 'form-submit' })).toBeDefined()
  // Filling one clears its ✗ only.
  await ui.input({ key: 'form-text', text: ENTRIES[1] })
  expect((await lines(ui)).filter(x => x.startsWith('✗ '))).toEqual(['✗ ' + FIX.done])
  await ui.unmount()
})

test('TARGET REPO: on a bundle with no defaultRepo an empty repo field is a ✗ on that field, and nothing is created', SIMPLE, async ($, on) => {
  const w = bundle()
  w.onRun = skill(w, '')
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  expect(await lines(ui)).toContain('5 Target repo: e.g. owner/name')
  await fillIn(ui, ENTRIES)
  await hot(ui, 'y')
  expect((await lines(ui)).filter(x => x.startsWith('✗ '))).toEqual(['✗ ' + FIX.repo])
  expect(w.files.has(P + '/garden-log/project.md')).toBe(false)
  await ui.input({ key: 'form-text', text: '5 acme/widgets' })
  await hot(ui, 'y')
  expect(await shown(ui)).toContain('Created "Garden "log"".')
  await ui.unmount()
})

test('CANCEL: x runs /loopd:new-project cancel and returns to the board with nothing saved', SIMPLE, async ($, on) => {
  const w = bundle()
  w.onRun = skill(w, 'widgets')
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const before = [...w.files.keys()].filter(k => k !== FORM_PATH).sort()
  await hot(ui, 'n')
  await fillIn(ui, ENTRIES.slice(0, 2))
  expect(await hot(ui, 'x')).toBe(true)
  expect(w.submitted[w.submitted.length - 1]).toMatchObject({ command: 'loopd:new-project', args: 'cancel' })
  expect(w.files.has(FORM_PATH)).toBe(false)
  expect([...w.files.keys()].sort()).toEqual(before)
  const text = await shown(ui)
  expect(text).toContain('Cancelled — nothing saved.')
  expect(text).toContain('Questions for you')
  expect(await ui.find({ key: 'new-project' })).toBeDefined()
  await ui.unmount()
})

test('EVERY KEY UNIQUE: the form draws y, x and r; the board adds n beside the inbox keys', SIMPLE, async ($, on) => {
  const w = inboxWorld()
  w.onRun = skill(w, 'widgets')
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const hotkeys = async () => (await ui.findAll({ type: 'Button' })).map((b: any) => b.props.hotkey).filter((k: unknown) => k !== undefined)
  const board = await hotkeys()
  expect(board).toEqual(['1', '2', 'm', 'l', 'c', 'd', 'n', 'r'])
  await hot(ui, 'n')
  const form = await hotkeys()
  expect(form).toEqual(['y', 'x', 'r'])
  const keys = (await ui.findAll({ type: 'Button' })).map((b: any) => b.key)
  for (const k of [board, form, keys]) expect(new Set(k).size).toBe(k.length)
  await ui.unmount()
})

test('a project the operator must approve step by step says so in one sentence', SIMPLE, async ($, on) => {
  const w = bundle()
  w.onRun = skill(w, 'widgets', w => scaffold(w, 'gated'))
  stubs(on, w)
  mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await fillIn(ui, ENTRIES)
  await hot(ui, 'y')
  expect(await shown(ui)).toContain('Created "Garden "log"". It moves only as far as the operator approves.')
  await ui.unmount()
})

test('NOTHING IS WRITTEN BY THE MOD: a refused run is one line, a turn that ends unmoved is said, nothing retries', SIMPLE, async ($, on) => {
  const w = bundle()
  const write = skill(w, 'widgets')
  w.onRun = write
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await fillIn(ui, ENTRIES)
  w.onRun = () => { throw new Error('the command is not available') }
  await hot(ui, 'y')
  expect((await shown(ui)).split('\n').filter(l => l.includes('Could not create the project: ')).length).toBe(1)
  expect(await ui.find({ key: 'form-submit' })).toBeDefined()
  // Queued, and its turn ended with nothing moved: the form comes back as it was.
  w.onRun = () => undefined
  await clock.advance(10000)
  await hot(ui, 'y')
  await clock.advance(1000)
  await $.turn.complete({ turnId: 'create', answer: '', durationMs: 500, isAborted: false, usage: undefined, reason: 'answer' })
  expect(await shown(ui)).toContain('The project was not created — the conversation says why.')
  expect(await lines(ui)).toContain('1 Title: Garden "log"')
  await ui.input({ key: 'form-text', text: '3 Someone' })
  await clock.advance(1000)
  await $.turn.complete({ turnId: 'fill', answer: '', durationMs: 500, isAborted: false, usage: undefined, reason: 'answer' })
  expect(await shown(ui)).toContain('The form did not change — see the conversation.')
  expect(await ui.find({ key: 'form-text' })).toBeDefined()
  await clock.advance(60000)
  expect(w.submitted.length).toBe(8)
  expect(w.files.has(P + '/garden-log/project.md')).toBe(false)
  expect(w.prompted).toEqual([])
  await ui.unmount()
})

test('a project someone else adds while a create is pending is not taken for it', SIMPLE, async ($, on) => {
  const w = bundle()
  const write = skill(w, 'widgets')
  w.onRun = (e: any) => {
    if (e.args !== 'submit') return write(e)
    w.files.set(P + '/other-thing/project.md', { text: '---\ntype: Project\ntitle: "Other thing"\nstatus: active\nautonomy: gated\n---\n', mtimeMs: 4000 })
  }
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await hot(ui, 'n')
  await fillIn(ui, ENTRIES)
  await hot(ui, 'y')
  await clock.advance(5000)
  let text = await shown(ui)
  expect(text).toContain('Other thing')
  expect(text).not.toContain('Created "')
  expect(text).toContain('Creating "Garden "log""…')
  write({ command: 'loopd:new-project', args: 'submit' })
  await clock.advance(5000)
  text = await shown(ui)
  expect(text).toContain('Created "Garden "log"". Its first questions will appear here.')
  await ui.unmount()
})

// ---------------------------------------------------------------- counts.json and AWAITING items
// One fixture pair, as status-line.sh and write-snapshot.sh write them: every AWAITING.md
// verb, a project row (review, close, continue) with no task, and sessions in all three states.
const ITEMS_SNAP = {
  ...SNAP,
  awaiting_items: [
    { verb: 'grant', slug: 'alpha', task: 'task-002' }, { verb: 'do', slug: 'alpha', task: 'task-001', text: 'SENTINEL never drawn' },
    { verb: 'answer', slug: 'alpha', task: 'task-002' }, { verb: 'review', slug: 'beta', task: '' },
    { verb: 'merge', slug: 'alpha', task: 'task-003' }, { verb: 'close', slug: 'beta', task: '' }, { verb: 'continue', slug: 'gamma', task: '' },
  ],
}
const FIXTURE_COUNTS = {
  in_progress: 2, in_review: 1, sessions: { working: 2, idle: 1, dead: 1 }, need_you: 7, queue: 'on',
  task_sessions: { 'projects/alpha/tasks/task-001.md': 'working', 'projects/gamma/tasks/task-004.md': 'dead' },
  written_at: SNAP.generated_at,
}
const countOf = (rows: string[], h: string) => { const r = rows.find(x => x.startsWith(h)); const m = r && r.match(/\((\d+|\?)\)$/); return m ? m[1] : r === h ? '0' : 'absent' }

test('SAME NUMBERS: every section count is the value counts.json gives, and no NEEDS YOU row is built from the snapshot', ONLY, async ($, on) => {
  const w = world(ITEMS_SNAP, true, FIXTURE_COUNTS)
  stubs(on, w)
  copies(on, () => ({ value: { isCopied: true } }))
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  const c = FIXTURE_COUNTS
  expect(countOf(rows, 'IN PROGRESS')).toBe(String(c.in_progress))
  expect(countOf(rows, 'IN REVIEW')).toBe(String(c.in_review))
  expect(countOf(rows, 'NEEDS YOU')).toBe(String(c.need_you))
  expect(rows[3]).toMatch(/^ +3 min ago$/)
  expect(rows).toContain('   ' + c.sessions.working + ' working · ' + c.sessions.idle + ' idle · ' + c.sessions.dead + ' dead')
  expect(rows.slice(rows.indexOf('IN PROGRESS (2)'))).toEqual([
    'IN PROGRESS (2)', ' ', '   2 working · 1 idle · 1 dead', ' ',
    '   software-engineer  Ship the' + ' '.repeat(8) + 'working', ' '.repeat(22) + 'widget',
    '   unassigned  G3' + ' '.repeat(24) + 'dead',
    ' ', ' ', 'IN REVIEW (1)', ' ', '   software-engineer  Merge me',
    ' ', ' ', 'NEEDS YOU (7)', ' ',
    ROWS_HINT,
    ' ', '─'.repeat(45), ' ', NEVER, ' ',
  ])
  // A project's count is its AWAITING items; a close is its `done`, not a count.
  expect(rows).toContain('● alpha' + ' '.repeat(18) + '4 need you · running')
  expect(rows).toContain('✓ beta' + ' '.repeat(21) + '1 needs you · done')
  expect(rows).toContain('● gamma' + ' '.repeat(27) + '1 needs you')
  expect(rows.join('\n')).not.toContain('counts unavailable')
  expect(await shown(ui)).not.toContain('SENTINEL')
  await ui.unmount()
})

const HINT = 'counts unavailable — run /loopd:init'

test('COUNTS UNAVAILABLE: no counts.json keeps the layout with ? and one hint under the buttons', ONLY, async ($, on) => {
  const w = world(SNAP, true, null)
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(rows.slice(0, 6)).toEqual([...header(45), ' '.repeat(36) + '3 min ago', ' ', 'PROJECTS (6)'])
  for (const h of ['IN PROGRESS', 'IN REVIEW', 'NEEDS YOU']) expect(countOf(rows, h)).toBe('?')
  expect(rows).toContain('   ? working · ? idle · ? dead')
  expect(rows).toContain('   software-engineer  Ship the widget' + ' '.repeat(7) + '?')
  expect(rows).toContain('● alpha' + ' '.repeat(28) + '2 need you')      // labels stay with no counts.json, as the bar's
  expect(rows.slice(rows.indexOf('NEEDS YOU (?)'))).toEqual(['NEEDS YOU (?)', ' ', ROWS_HINT, ' ', '─'.repeat(45), ' ', NEVER, ' ', HINT])
  expect(rows.filter(r => r === HINT)).toHaveLength(1)
  expect(rows.join('\n')).not.toContain('.loopd/counts.json')
  await ui.unmount()
})

test('COUNTS UNAVAILABLE: an unparseable counts.json is the same ? and hint; a null count is ? with no hint', ONLY, async ($, on) => {
  const w = world(SNAP, true, '{ not json')
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  let rows = await rowsOf(ui)
  expect(rows[5]).toBe('PROJECTS (6)')
  expect([countOf(rows, 'IN PROGRESS'), countOf(rows, 'IN REVIEW')]).toEqual(['?', '?'])
  expect(rows).toContain('   ? working · ? idle · ? dead')
  expect(rows[rows.length - 1]).toBe(HINT)

  w.files.set(COUNTS, { text: JSON.stringify({ ...FIXTURE_COUNTS, in_review: null, sessions: { working: 2, idle: null, dead: 1 } }), mtimeMs: GENERATED })
  await ui.press({ key: 'refresh' })
  rows = await rowsOf(ui)
  expect(rows[5]).toBe('PROJECTS (6)')
  expect([countOf(rows, 'IN PROGRESS'), countOf(rows, 'IN REVIEW'), countOf(rows, 'NEEDS YOU')]).toEqual(['2', '?', '7'])
  expect(rows).toContain('   2 working · ? idle · 1 dead')
  expect(rows).not.toContain(HINT)
  await ui.unmount()
})

test('QUEUE OFF: the bar prints no need-you segment, so the pane draws no header count and no NEEDS YOU', ONLY, async ($, on) => {
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: null, queue: 'off' })
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(rows[3]).toBe(' '.repeat(36) + '3 min ago')
  expect(rows[5]).toBe('PROJECTS (6)')
  expect(countOf(rows, 'NEEDS YOU')).toBe('absent')
  await ui.unmount()
})

test('QUEUE OFF: no project carries a need-you label, on the task-verb fallback or off awaiting_items', ONLY, async ($, on) => {
  // awaiting: false — write-snapshot.sh leaves awaiting_items out, and alpha's tasks still carry their verbs.
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: null, queue: 'off' })
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  expect(SNAP.projects[0]?.tasks.some(t => t.awaiting === 'answer')).toBe(true)
  let rows = await rowsOf(ui)
  expect(rows).toContain('● alpha' + ' '.repeat(31) + 'running')
  expect(rows.join('\n')).not.toMatch(/need(s)? you/)
  w.files.set(SNAPSHOT, { text: JSON.stringify(ITEMS_SNAP), mtimeMs: 2000 })
  await ui.press({ key: 'refresh' })
  rows = await rowsOf(ui)
  expect(rows).toContain('● alpha' + ' '.repeat(31) + 'running')
  expect(rows.join('\n')).not.toMatch(/need(s)? you/)
  await ui.unmount()
})

test('AWAITING READ FAILURE: awaiting_items null is unknown — NEEDS YOU (?) with no rows and no task-verb fallback', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: null }, true, FIXTURE_COUNTS)
  stubs(on, w)
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(rows.slice(rows.indexOf('NEEDS YOU (?)'))).toEqual(['NEEDS YOU (?)', ' ', ' ', '─'.repeat(45), ' ', NEVER, ' '])
  expect(rows).toContain('● alpha' + ' '.repeat(31) + 'running')   // no fallback count either
  expect(await ui.findAll({ type: 'Button' }).then((b: any[]) => b.filter(x => String(x.key).startsWith('copy-need-')))).toEqual([])
  await ui.unmount()
})

test('INFO LINE: a note is drawn under the buttons, which never move; it is gone after the poll at +10 s, and the hint returns', ONLY, async ($, on) => {
  const w = world(SNAP, true, null)
  stubs(on, w)
  copies(on)
  const clock = mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const place = async () => {
    const d = ((await ui.drawn()) as any).children
    const at = d.findIndex((c: any) => c.type === 'Box' && c.props.key === 'buttons')
    return [at, d.slice(at + 1).map(flat)]
  }
  const [at] = await place()
  expect(await place()).toEqual([at, [' ', HINT]])
  await ui.press({ key: 'copy-project-1' })
  expect(await place()).toEqual([at, [' ', 'copied: beta']])
  // It starts where the buttons do: neither is indented inside the pane's padding.
  expect([((await ui.drawn()) as any).children[at].props.paddingLeft, ((await place())[1] as string[])[1]?.search(/\S/)]).toEqual([undefined, 0])
  await clock.advance(9000)
  expect(await place()).toEqual([at, [' ', 'copied: beta']])
  await clock.advance(1000)
  expect(await place()).toEqual([at, [' ', HINT]])
  await ui.unmount()
})

test('INFO LINE: answer queued does not expire while the run is in flight', ONLY, async ($, on) => {
  const w = world(SNAP)
  const clock = mock.clock(on, { now: GENERATED })
  stubs(on, w, true, () => clock.sleep(30000))
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await ui.press({ key: 'answer' })
  await clock.advance(15000)
  expect(await footer(ui)).toEqual(['answer queued'])
  await clock.advance(15000)
  expect(await footer(ui)).toEqual([])
  await ui.unmount()
})

test('TICK: a working tick is named apart from task sessions, and with no task in progress the empty line says so', ONLY, async ($, on) => {
  const idle = needSnap('x')   // no task in progress
  const cases: [any, Record<string, number>, string, string][] = [
    [idle, { working: 1, idle: 0, dead: 0, tick_working: 1 }, '   1 working (tick) · 0 idle · 0 dead', '   no task in progress — tick running'],
    [idle, { working: 0, idle: 1, dead: 0, tick_working: 0 }, '   0 working · 1 idle · 0 dead', '   nothing right now'],
    [SNAP, { working: 1, idle: 1, dead: 0, tick_working: 0 }, '   1 working · 1 idle · 0 dead', '   software-engineer  Ship the' + ' '.repeat(8) + 'working'],
    [SNAP, { working: 2, idle: 1, dead: 0, tick_working: 1 }, '   2 working (1 tick) · 1 idle · 0 dead', '   software-engineer  Ship the' + ' '.repeat(8) + 'working'],
  ]
  const w = world(idle)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  let m = 2000
  for (const [snap, sessions, line, first] of cases) {
    w.files.set(SNAPSHOT, { text: JSON.stringify(snap), mtimeMs: m++ })
    w.files.set(COUNTS, { text: JSON.stringify({ ...(countsOf(snap) as any), sessions }), mtimeMs: m++ })
    await ui.press({ key: 'refresh' })
    const rows = await rowsOf(ui)
    const at = rows.indexOf(line)
    expect([line, at > -1]).toEqual([line, true])
    expect(rows[at + 2]).toBe(first)
  }
  await ui.unmount()
})

test('IN-SESSION: an in-session subagent joins the working count and gets its own row; none leaves the band as it was', ONLY, async ($, on) => {
  const idle = needSnap('x')   // no task in progress
  const one = [{ type: 'general-purpose', description: 'Design owed' }]
  const cases: [any, Record<string, number>, unknown[], string, string][] = [
    // Nothing in progress but one subagent: counted, its row replaces `nothing right now`.
    [idle, { working: 0, idle: 1, dead: 0, tick_working: 0, in_session: 1 }, one,
      '   1 working · 1 idle · 0 dead', '   general-purpose  Design owed' + ' '.repeat(4) + 'in-session'],
    // Beside the tick: the tick is no longer the whole working count.
    [idle, { working: 1, idle: 0, dead: 0, tick_working: 1, in_session: 1 }, one,
      '   2 working (1 tick) · 0 idle · 0 dead', '   general-purpose  Design owed' + ' '.repeat(4) + 'in-session'],
    // Under a task row, never instead of it.
    [SNAP, { working: 1, idle: 1, dead: 0, tick_working: 0, in_session: 1 }, one,
      '   2 working · 1 idle · 0 dead', '   software-engineer  Ship the' + ' '.repeat(8) + 'working'],
    // None: the band and the empty line exactly as before.
    [idle, { working: 0, idle: 1, dead: 0, tick_working: 0, in_session: 0 }, [],
      '   0 working · 1 idle · 0 dead', '   nothing right now'],
  ]
  const w = world(idle)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  let m = 3000
  for (const [snap, sessions, agents, band, first] of cases) {
    w.files.set(SNAPSHOT, { text: JSON.stringify(snap), mtimeMs: m++ })
    w.files.set(COUNTS, { text: JSON.stringify({ ...(countsOf(snap) as any), sessions, in_session_agents: agents }), mtimeMs: m++ })
    await ui.press({ key: 'refresh' })
    const rows = await rowsOf(ui)
    const at = rows.indexOf(band)
    expect([band, at > -1]).toEqual([band, true])
    expect(rows[at + 2]).toBe(first)
    expect(rows.filter(r => r.endsWith('in-session')).length).toBe(agents.length)
    if (agents.length) expect(rows).not.toContain('   nothing right now')
  }
  await ui.unmount()
})

test('a zero in_review still draws IN REVIEW (0)', ONLY, async ($, on) => {
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, in_review: 0 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  expect(countOf(await rowsOf(ui), 'IN REVIEW')).toBe('0')
  expect(await rowsOf(ui)).toContain('IN REVIEW (0)')
  await ui.unmount()
})

// Two owners on one bundle: `mine` is write-snapshot.sh's task-owner.sh verdict per project.
function ownersSnap() {
  const t = (id: string, title: string, status: string) =>
    ({ id, title, status, assignee: 'software-engineer', in_flight: false, pr_mergeable: 'MERGEABLE', awaiting: '', prs: [] })
  const p = (slug: string, status: string, owner: string, mine: boolean | undefined, tasks: any[], awaiting_close = false) =>
    ({ slug, title: slug, status, owner, ...(mine === undefined ? {} : { mine }), awaiting_close, phase_progress: { done: 0, total: 0 }, tasks })
  return {
    ...SNAP, counts: { projects: 7, tasks: 12, awaiting: 1 },
    projects: [
      p('agent-identity', 'paused', 'jdoe', false, [t('task-001', 'Wait', 'draft')]),
      p('leadership-offsite', 'done', 'jdoe', false, []),
      p('billing-export-v2', 'active', 'jdoe', false, [t('task-001', 'Export ledger rows as CSV', 'in-progress'), t('task-002', 'Invoice PDF footer', 'in-review'),
        t('task-003', LONG, 'in-progress'), ...[4, 5, 6].map(i => t('task-00' + i, 'x', 'done')), t('task-007', 'y', 'draft')]),
      p('smartphone', 'active', 'me', true, [t('task-001', 'Own work', 'in-progress'), t('task-002', 'z', 'done')]),
      p('claims', 'active', '', undefined, [t('task-001', 'z', 'done')], true),
      p('no-tag', 'active', 'not a login!', false, [t('task-001', 'Shaped badly', 'in-review')]),
      p('dashed', 'active', 'jdoe--x', false, []),
    ],
  }
}
function ownersCounts(snap: any): unknown {
  const status: Record<string, string> = {}
  for (const p of snap.projects) for (const t of p.tasks) if (t.status === 'in-progress' || t.status === 'in-review') status['projects/' + p.slug + '/tasks/' + t.id + '.md'] = t.status
  return { ...(countsOf(snap) as any), task_status: status, task_sessions: { 'projects/billing-export-v2/tasks/task-001.md': 'working' } }
}

test('OTHER OWNERS: own projects first, then a blank line and one dim line each with @login, closed last; their tasks are one dim +N line per section, out of the count', ONLY, async ($, on) => {
  const snap = ownersSnap()
  const w = world(snap, true, ownersCounts(snap))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  const at = rows.indexOf('PROJECTS (7)')
  expect(rows.slice(at, rows.indexOf('IN PROGRESS (1)') - 2)).toEqual([
    'PROJECTS (7)',
    ' ',
    '● smartphone',
    '  █████░░░░░  1/2',
    ' ',
    '✓ claims' + ' '.repeat(33) + 'done',          // no `mine` key: an older snapshot, drawn as mine
    '  ██████████  1/1',
    ' ',
    '● billing-export-v2' + ' '.repeat(16) + '@jdoe  3/7',
    '● no-tag' + ' '.repeat(34) + '0/1',          // an owner that is not a login: no tag
    '● dashed',                                    // `jdoe--x` fails the shape; no tasks, no fraction
    '○ agent-identity' + ' '.repeat(16) + '@jdoe  paused',
    ' ',
    '✓ leadership-offsite' + ' '.repeat(19) + 'closed',
  ])
  const prog = rows.slice(rows.indexOf('   1 working · 1 idle · 0 dead') + 2)
  expect(prog.slice(0, prog.indexOf(' '))).toEqual([
    '   software-engineer  Own work' + ' '.repeat(14) + '—',
    '   +2 by @jdoe',
  ])
  // An owner that is not a login is still counted, unnamed.
  expect(section(rows, 'IN REVIEW (0)')).toEqual(['   none', '   +1 by @jdoe · +1 by another owner'])
  for (const r of rows) expect(cols(r)).toBeLessThanOrEqual(45)

  // Every segment of another owner's row is the closed grey; own rows keep their colours.
  const texts = await ui.findAll({ type: 'Text' })
  const look = (s: string) => texts.filter((el: any) => el.text === s).map((el: any) => el.props.color)
  for (const s of ['billing-export-v2', 'agent-identity', '○ ', '   +2 by @jdoe', '   +1 by @jdoe · +1 by another owner'])
    expect([s, look(s)]).toEqual([s, ['#6c7488']])
  expect(look('● ')).toEqual(['#86BBD8', '#6c7488', '#6c7488', '#6c7488'])
  const tagged = texts.filter((el: any) => el.props.color !== undefined && el.text.includes('@jdoe'))
  expect(tagged.map((el: any) => el.props.color)).toEqual(Array(4).fill('#6c7488'))   // two project tails, two +N lines
  expect(look('closed')).toEqual(['#6c7488'])
  expect(look('smartphone')).toEqual(['text'])
  expect(look('Own work')).toEqual(['text'])
  expect(look('   software-engineer  ')).toContain('#86BBD8')
  const text = await shown(ui)
  expect(text).not.toContain('@me')
  expect(text).not.toContain('not a login')
  expect(text).not.toContain('jdoe--x')
  for (const s of ['Export ledger', 'Invoice PDF footer', 'Shaped badly']) expect(text).not.toContain(s)
  // counts.json counts every owner (3 and 2); the task headings count only the rows listed.
  expect([countOf(rows, 'IN PROGRESS'), countOf(rows, 'IN REVIEW'), countOf(rows, 'PROJECTS')]).toEqual(['1', '0', '7'])
  await ui.unmount()

  for (const body of [45, 100]) {
    const u = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: body }, surface: 'terminal' })
    const r = await rowsOf(u)
    for (const x of r) expect(2 + cols(x)).toBeLessThanOrEqual(body - 2)
    expect(r.join('\n')).toContain('@jdoe')
    await u.unmount()
  }
})

// tests/status-line.test.sh reads OWNER_COUNTS (keep it one JSON line): the counts.json fields status-line.sh writes
// for one own and one other owner's in-progress task, and `bar`, the segment it prints for them.
const OWNER_COUNTS = {"in_progress": 2, "in_review": 0, "task_status": {"projects/mine/tasks/task-001.md": "in-progress", "projects/theirs/tasks/task-001.md": "in-progress"}, "task_owner": {"projects/theirs/tasks/task-001.md": "example-user-008"}, "bar": "1 in progress (+1 by @example-user-008)"}

test('OTHER OWNERS: counts.json\'s task_owner decides, never the snapshot — the heading and the +N line are the bar\'s numbers', ONLY, async ($, on) => {
  const project = (slug: string, mine: boolean) => ({ slug, status: 'active', awaiting_close: false, mine, owner: mine ? '' : 'jdoe',
    tasks: [{ id: 'task-001', title: 'Task of ' + slug, status: 'in-progress', assignee: 'software-engineer' }] })
  const { bar, ...fields } = OWNER_COUNTS
  const [, mine, by] = bar.match(/^(\d+) in progress \((.*)\)$/)!
  const snap = (flipped: boolean) => ({ ...SNAP, projects: [project('mine', !flipped), project('theirs', flipped)] })
  const w = world(snap(false), true, { ...FIXTURE_COUNTS, ...fields, task_sessions: {} })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  for (const flipped of [false, true]) {
    w.files.set(SNAPSHOT, { text: JSON.stringify(snap(flipped)), mtimeMs: 2000 + +flipped })
    await ui.press({ key: 'refresh' })
    const rows = await rowsOf(ui)
    expect(rows).toContain('IN PROGRESS (' + mine + ')')
    expect(rows).toContain('   ' + by)
    expect([rows.some(r => r.includes('Task of mine')), rows.some(r => r.includes('Task of theirs'))]).toEqual([true, false])
  }
  await ui.unmount()
})

test('OTHER OWNERS: a bundle with no owner anywhere draws as today — no blank group, no tag, nothing dim', ONLY, async ($, on) => {
  const snap = ownersSnap()
  snap.projects = snap.projects.map((p: any) => ({ ...p, owner: '', mine: true }))
  const w = world(snap, true, ownersCounts(snap))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const text = await shown(ui)
  expect(text).not.toContain('@')
  const rows = await rowsOf(ui)
  expect(rows.filter(r => r.startsWith('● ') || r.startsWith('○ ') || r.startsWith('✓ ')).length).toBe(7)
  for (let i = 1; i < rows.length; i++) if (/^[●○✓] /.test(rows[i] ?? '')) expect(rows[i - 1]).toBe(' ')
  const own = (await ui.findAll({ type: 'Text' })).filter((el: any) => ['Own work', 'Export ledger', 'rows as CSV', 'billing-export-v2'].includes(el.text))
  expect(own.map((el: any) => el.props.color)).toEqual(Array(4).fill('text'))
  expect(text).not.toMatch(/\+\d+ by/)
  expect([countOf(rows, 'IN PROGRESS'), countOf(rows, 'IN REVIEW')]).toEqual(['3', '2'])
  expect(section(rows, 'IN REVIEW (2)')).toEqual(['   software-engineer  Invoice PDF footer', '   software-engineer  Shaped badly'])
  await ui.unmount()
})

test('OTHER OWNERS: two named owners share one +N line per section, in the order counts.json lists them; own rows listed and counted', ONLY, async ($, on) => {
  const snap: any = ownersSnap()
  const t = (id: string, title: string, status: string) =>
    ({ id, title, status, assignee: 'software-engineer', in_flight: false, pr_mergeable: 'MERGEABLE', awaiting: '', prs: [] })
  snap.projects = [
    ...snap.projects.filter((p: any) => ['billing-export-v2', 'smartphone'].includes(p.slug)),
    { ...snap.projects[0], slug: 'quotes', owner: 'example-user-008', mine: false, status: 'active', tasks: [t('task-001', 'Quote A', 'in-review'), t('task-002', 'Quote B', 'in-review')] },
  ]
  snap.projects[1].tasks.push(t('task-003', 'Add quote PDF export', 'in-review'))
  const w = world(snap, true, ownersCounts(snap))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(section(rows, 'IN REVIEW (1)')).toEqual(['   software-engineer  Add quote PDF export', '   +1 by @jdoe · +2 by @example-user-008'])
  expect(countOf(rows, 'IN PROGRESS')).toBe('1')
  for (const r of rows) expect(cols(r)).toBeLessThanOrEqual(45)
  await ui.unmount()
})

test('OTHER OWNERS: eight owners wrap at entry boundaries past three lines, every owner and count drawn, nothing cut', ONLY, async ($, on) => {
  const snap: any = ownersSnap()
  const t = (id: string, status: string) =>
    ({ id, title: id, status, assignee: 'software-engineer', in_flight: false, pr_mergeable: 'MERGEABLE', awaiting: '', prs: [] })
  const owners = [1, 2, 3, 4, 5, 6, 7, 8].map(i => 'loopd-test-owner-0' + i)
  snap.projects = [
    snap.projects.find((p: any) => p.slug === 'smartphone'),
    ...owners.map((o, i) => ({ ...snap.projects[0], slug: 'p' + i, owner: o, mine: false, status: 'active',
      tasks: Array.from({ length: i + 1 }, (_, k) => t('task-0' + (10 + k), 'in-review')) })),
  ]
  const w = world(snap, true, ownersCounts(snap))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  const sum = section(rows, 'IN REVIEW (0)').slice(1)
  expect(sum.length).toBeGreaterThan(3)
  for (const r of sum) expect([r, cols(r) <= 45, r.includes('…')]).toEqual([r, true, false])
  expect(sum.map(r => r.trim()).join(' · ').split(' · ')).toEqual(owners.map((o, i) => '+' + (i + 1) + ' by @' + o))
  await ui.unmount()
})

// RUNNING: a project row says `running` while one of its tasks has a working session in task_sessions.
function runningSnap() {
  const t = (id: string, status = 'in-progress') =>
    ({ id, title: id, status, assignee: 'software-engineer', in_flight: false, pr_mergeable: 'MERGEABLE', awaiting: '', prs: [] })
  const p = (slug: string, tasks: any[], more: any = {}) =>
    ({ slug, title: slug, status: 'active', owner: '', mine: true, awaiting_close: false, phase_progress: { done: 0, total: 0 }, tasks, ...more })
  return {
    ...SNAP, counts: { projects: 9, tasks: 10, awaiting: 2 },
    projects: [
      p('busy', [t('task-001'), t('task-002', 'draft')]),
      p('asking', [t('task-001')]),
      p('a-project-slug-far-too-long-for-the-pane', [t('task-001')]),
      p('resting', [t('task-001')]),
      p('stalled', [t('task-001')]),
      p('unseen', [t('task-001')]),
      p('theirs', [t('task-001')], { owner: 'example-user-008', mine: false }),
      p('shut', [t('task-001', 'done')], { status: 'done' }),
    ],
    awaiting_items: [{ verb: 'answer', slug: 'asking', task: 'task-001' }, { verb: 'merge', slug: 'asking', task: 'task-001' },
      { verb: 'answer', slug: 'a-project-slug-far-too-long-for-the-pane', task: 'task-001' }],
  }
}
const RUNNING_SESSIONS = {
  'projects/busy/tasks/task-001.md': 'working', 'projects/busy/tasks/task-002.md': 'idle',
  'projects/asking/tasks/task-001.md': 'working', 'projects/a-project-slug-far-too-long-for-the-pane/tasks/task-001.md': 'working',
  'projects/resting/tasks/task-001.md': 'idle', 'projects/stalled/tasks/task-001.md': 'dead',
  'projects/theirs/tasks/task-001.md': 'working', 'projects/shut/tasks/task-001.md': 'working',
}
const runningCounts = (task_sessions: unknown, tick = 0) =>
  ({ ...(countsOf(runningSnap()) as any), sessions: { working: 5 + tick, idle: 2, dead: 1, tick_working: tick }, need_you: 3, task_sessions })
const edge = (left: string, tail: string) => left + ' '.repeat(45 - cols(left) - cols(tail)) + tail
const projectRows = (rows: string[]) => rows.slice(rows.findIndex(r => r.startsWith('PROJECTS')), rows.findIndex(r => r.startsWith('IN PROGRESS')))

test('RUNNING: a working task session draws `running` in green at the right of its own project row, after need-you; nothing else does', ONLY, async ($, on) => {
  const w = world(runningSnap(), true, runningCounts(RUNNING_SESSIONS, 1))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = projectRows(await rowsOf(ui))
  expect(rows).toContain(edge('● busy', 'running'))
  expect(rows).toContain(edge('● asking', '2 need you · running'))
  // A longer tail shortens the slug, never the tail.
  expect(rows).toContain('● a-project-slug-far-t… 1 needs you · running')
  for (const r of rows) expect(cols(r)).toBeLessThanOrEqual(45)
  // idle, dead, no session, another owner's project, a closed project: no label.
  for (const s of ['resting', 'stalled', 'unseen']) expect(rows).toContain('● ' + s)
  expect(rows.find(r => r.includes('theirs'))).not.toContain('running')
  expect(rows).toContain(edge('✓ shut', 'closed'))
  expect(rows.filter(r => r.includes('running'))).toHaveLength(3)
  // Each word in its own colour, plain text: no border, background or inverse.
  const segs = await ui.findAll({ type: 'Text' })
  const colour = (t: string) => segs.filter((el: any) => el.text === t).map((el: any) => el.props.color)
  expect(colour('running')).toEqual(['#76d6a4'])
  expect(colour(' · running')).toEqual(['#76d6a4', '#76d6a4'])
  expect(colour('2 need you')).toEqual(['#DA627D'])
  for (const el of segs.filter((el: any) => el.text.endsWith('running') && el.text.length <= 10)) {
    expect([el.props.borderStyle, el.props.backgroundColor, el.props.inverse, el.props.bold]).toEqual([undefined, undefined, undefined, undefined])
  }
  for (const box of await ui.findAll({ type: 'Box' })) expect(box.props.borderStyle).toBeUndefined()
  await ui.unmount()
})

test('RUNNING: only the PM tick working, or task_sessions unreadable, draws no `running` and no `?` on any project row', ONLY, async ($, on) => {
  const quiet = Object.fromEntries(Object.keys(RUNNING_SESSIONS).map(k => [k, 'idle']))
  const w = world(runningSnap(), true, runningCounts(quiet, 1))
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  let rows = projectRows(await rowsOf(ui))
  expect(rows.join('\n')).not.toContain('running')
  expect(rows).toContain('● busy')

  w.files.set(COUNTS, { text: JSON.stringify(runningCounts(undefined)), mtimeMs: GENERATED })
  await ui.press({ key: 'refresh' })
  const all = await rowsOf(ui)
  expect(all).toContain(edge('   software-engineer  task-001', '?'))   // counts.tasks is null: IN PROGRESS draws ?
  rows = projectRows(all)
  expect(rows.join('\n')).not.toMatch(/running|\?/)
  expect(rows).toContain(edge('● asking', '2 need you'))
  await ui.unmount()
})

test('SIMPLE HAS NO SWITCH: no Projects or Metrics button, and METRICS.json is never touched', SIMPLE, async ($, on) => {
  const w = bundle()
  w.files.set(METRICS, { text: JSON.stringify(MET), mtimeMs: 700 })
  w.readOf = []; w.statOf = []
  stubs(on, w)
  const clock = mock.clock(on)
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await clock.advance(5000)
  const keys = (await ui.findAll({ type: 'Button' })).map((b: any) => String(b.key))
  expect(keys.filter(k => k.startsWith('view-'))).toEqual([])
  expect(await everything(ui)).not.toMatch(/Metrics|METRICS/)
  expect([...w.statOf!, ...w.readOf!]).not.toContain(METRICS)
  await ui.unmount()
})

// ---------------------------------------------------------------- decision runs and the held verb
// tests/snapshot.test.sh reads PARITY (keep it one JSON line) and pins counts.sh's ab_need_you to `rows`.
const PARITY = {"items": [{"verb": "review", "slug": "alpha", "task": "", "decision": "D1", "id": null}, {"verb": "review", "slug": "alpha", "task": "", "decision": "D3", "id": null}, {"verb": "review", "slug": "alpha", "task": "", "decision": "D7", "id": null}, {"verb": "review", "slug": "beta", "task": "", "decision": "D1", "id": null}, {"verb": "review", "slug": "alpha", "task": "", "decision": "D9", "id": null}, {"verb": "review", "slug": "alpha", "task": "", "decision": "", "id": null}, {"verb": "review", "slug": "alpha", "task": "", "decision": "D2", "id": null}, {"verb": "held", "slug": "alpha", "task": "task-001", "decision": "", "id": null}, {"verb": "inputs", "slug": "beta", "task": "", "decision": "", "id": null}], "rows": 7}
const needOf = (rows: string[], slug: string) => (rows.find(r => r.startsWith('● ' + slug + ' ')) || '').match(/(\d+) needs? you/)?.[1] || '0'
const ten = Array.from({ length: 10 }, (_, i) => ({ verb: 'review', slug: 'alpha', task: '', decision: 'D' + (i + 1) }))

test('DECISIONS: ten decision reviews of one project count once on its PROJECTS row; held counts too', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: [...ten, { verb: 'held', slug: 'alpha', task: 'task-003', decision: '' }] }, true, { ...FIXTURE_COUNTS, need_you: 2 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(needOf(rows, 'alpha')).toBe('2')
  expect(countOf(rows, 'NEEDS YOU')).toBe('2')
  await ui.unmount()
})

test('DECISIONS: runs apart stay apart and a label-less item breaks a run — the PROJECTS rows add up to counts.sh\'s number', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: PARITY.items }, true, { ...FIXTURE_COUNTS, need_you: PARITY.rows })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  const rows = await rowsOf(ui)
  const beta = +((rows.find(r => r.startsWith('✓ beta ')) || '').match(/(\d+) needs? you/)?.[1] || 0)
  expect(+needOf(rows, 'alpha') + beta).toBe(PARITY.rows)
  await ui.unmount()
})

// tests/needs-you-block.test.sh reads NEEDS_PARITY (keep it one JSON line): write-snapshot.sh's items for
// tests/fixtures/needs-you-block/parity.md, and needs-you-block.sh's reply tokens and all-at-once line for it.
// Here it is the snapshot beside the contract block: no row is built from it.
const NEEDS_PARITY = {"awaiting_items": [{"verb": "review", "slug": "alpha", "task": "", "decision": "D1", "id": 4}, {"verb": "review", "slug": "alpha", "task": "", "decision": "D2", "id": 5}, {"verb": "approve", "slug": "alpha", "task": "task-001", "decision": "", "id": 12}, {"verb": "answer", "slug": "alpha", "task": "task-002", "decision": "", "id": 7}, {"verb": "merge", "slug": "alpha", "task": "task-003", "decision": "", "id": 9}], "awaiting_all": "ok 4 5; prom 12; ans 7; mrg 9", "tokens": ["ok 4", "ok 5", "prom 12", "ans 7", "mrg 9"], "all": "All items at once, with the recommendations: ok 4 5; prom 12; ans 7; mrg 9"}
// tests/needs-you-block.test.sh reads NEEDS_CONTRACT (keep it one JSON line): the `rendered` and `shown` of
// tests/fixtures/needs-you-block/contract.json, the bytes needs-you-block.sh prints for contract.md, and for it
// with contract.extra once contract-answered.md answers row 9.
const NEEDS_CONTRACT = {"rendered": "ℹ️ **Needs you:**\n- #2 ⛔ **unblock** — [Blocked](/projects/p/tasks/u.md) · blocked: the vault token expired \\(401\\) · Recommend: unblock — once it clears, else cancel it\n`/loopd:answer projects/p/tasks/u.md`\n- #4 ⛔ **unblock** — [Parked](/projects/p/tasks/k.md) · parked: session gone · [r#5](https://github.com/o/r/pull/5) draft · checks fail · read 2026-12-09T09:00:00Z · Recommend: unblock — fresh round on the kept branch\n`/loopd:answer projects/p/tasks/k.md`\n- #3 👉 **do** — [Handed](/projects/p/tasks/h.md) · rotate the key · Recommend: do the step — then reply done `done 3`\n- #5 ❓ **answer** — [Ask](/projects/p/tasks/q.md) · Q1: x · Recommend: y `ans 5`\n- #6 ❓ **answer** — [Open](/projects/p/tasks/o.md) · Q1: z · Recommend: none — not given `ans 6`\n- #7 🧰 **grant** — [Tool](/projects/p/tasks/g.md) · Q2: install the foo CLI · Recommend: yes, with brew `ans 7`\n- #9 ❓ **answer** — [Answered](/projects/p/tasks/n.md) · Q1: w · Recommend: v `ans 9`\n- #8 👀 **review** — [Proj](/projects/p/project.md) · D1: SENTINEL-DECISION · Recommend: ok `ok 8`\n- #10 ✅ **prom** — [A](/projects/p/tasks/a.md) · refined · Recommend: prom — no flag on it `prom 10`\n- #11 ✅ **prom** — [B](/projects/p/tasks/b.md) · refined · Recommend: wait — deferred by grant `prom 11`\n- #12 ✅ **prom** — [C](/projects/p/tasks/c.md) · refined · Recommend: prom — no flag on it `prom 12`\n- #13 ✅ **prom** — [D](/projects/p/tasks/d.md) · unverified · refined · Recommend: wait — unverified `prom 13`\n- #20 🔀 **merge** — [M](/projects/p/tasks/m.md) · [r#3](https://github.com/o/r/pull/3) · ⚠ 1 warning · Recommend: mrg — cleared for merge `mrg 20`\n`gh pr merge 3 --repo o/r --squash --match-head-commit 0123456789abcdef0123456789abcdef01234567`\n- #21 🔀 **merge** — [W](/projects/p/tasks/w.md) · [r#4](https://github.com/o/r/pull/4) · ⚠ 1 warning · Recommend: wait — see the warning `mrg 21`\n- #30 🏁 **close** — [Proj](/projects/p/project.md) · all tasks terminal · Recommend: cls — project finished `cls 30`\nAll items at once, with the recommendations: `ans 5 7 9; ok 8; prom 10 12; mrg 20`\nOptional (2):\n- #24 👉 **do** — [Gated](/projects/p/tasks/r.md) · start it, or review the deliverable and close it · Recommend: start — a criterion still fails\n- #25 ⏸ **held** — [Held](/projects/p/tasks/l.md) · [r#6](https://github.com/o/r/pull/6) merge held: role session live · Recommend: wait — merge held\n", "shown": "ℹ️ **Needs you:**\n- #2 ⛔ **unblock** — [Blocked](/projects/p/tasks/u.md) · blocked: the vault token expired \\(401\\) · Recommend: unblock — once it clears, else cancel it\n`/loopd:answer projects/p/tasks/u.md`\n- #4 ⛔ **unblock** — [Parked](/projects/p/tasks/k.md) · parked: session gone · [r#5](https://github.com/o/r/pull/5) draft · checks fail · read 2026-12-09T09:00:00Z · Recommend: unblock — fresh round on the kept branch\n`/loopd:answer projects/p/tasks/k.md`\n- #3 👉 **do** — [Handed](/projects/p/tasks/h.md) · rotate the key · Recommend: do the step — then reply done `done 3`\n- #5 ❓ **answer** — [Ask](/projects/p/tasks/q.md) · Q1: x · Recommend: y `ans 5`\n- #6 ❓ **answer** — [Open](/projects/p/tasks/o.md) · Q1: z · Recommend: none — not given `ans 6`\n- #7 🧰 **grant** — [Tool](/projects/p/tasks/g.md) · Q2: install the foo CLI · Recommend: yes, with brew `ans 7`\n- #8 👀 **review** — [Proj](/projects/p/project.md) · D1: SENTINEL-DECISION · Recommend: ok `ok 8`\n- #10 ✅ **prom** — [A](/projects/p/tasks/a.md) · refined · Recommend: prom — no flag on it `prom 10`\n- #11 ✅ **prom** — [B](/projects/p/tasks/b.md) · refined · Recommend: wait — deferred by grant `prom 11`\n- #12 ✅ **prom** — [C](/projects/p/tasks/c.md) · refined · Recommend: prom — no flag on it `prom 12`\n- #13 ✅ **prom** — [D](/projects/p/tasks/d.md) · unverified · refined · Recommend: wait — unverified `prom 13`\n- #20 🔀 **merge** — [M](/projects/p/tasks/m.md) · [r#3](https://github.com/o/r/pull/3) · ⚠ 1 warning · Recommend: mrg — cleared for merge `mrg 20`\n`gh pr merge 3 --repo o/r --squash --match-head-commit 0123456789abcdef0123456789abcdef01234567`\n- #21 🔀 **merge** — [W](/projects/p/tasks/w.md) · [r#4](https://github.com/o/r/pull/4) · ⚠ 1 warning · Recommend: wait — see the warning `mrg 21`\n- #30 🏁 **close** — [Proj](/projects/p/project.md) · all tasks terminal · Recommend: cls — project finished `cls 30`\n- #31 👉 **do** — restart the stuck runner · Recommend: go — nobody else can `go 31`\nAll items at once, with the recommendations: `ans 5 7; ok 8; prom 10 12; mrg 20`\nOptional (2):\n- #24 👉 **do** — [Gated](/projects/p/tasks/r.md) · start it, or review the deliverable and close it · Recommend: start — a criterion still fails\n- #25 ⏸ **held** — [Held](/projects/p/tasks/l.md) · [r#6](https://github.com/o/r/pull/6) merge held: role session live · Recommend: wait — merge held\n"}
// tests/needs-you-block.test.sh reads NEEDS_OPTIONAL (keep it one JSON line): write-snapshot.sh's items and need_you for
// tests/fixtures/needs-you-block/optional.md, whose ## Optional rows are in no count; rendered is its block.
const NEEDS_OPTIONAL = {"awaiting_items": [{"verb": "approve", "slug": "alpha", "task": "task-001", "decision": "", "id": 12}], "need_you": 1, "rendered": "ℹ️ **Needs you:**\n- #12 ✅ **prom** — [Ship it](/projects/alpha/tasks/task-001.md) · refined · Recommend: prom — no flag on it `prom 12`\nOptional (2):\n- #7 👉 **do** — [Ask](/projects/alpha/tasks/task-002.md) · start it, or review the deliverable and close it · Recommend: start — a criterion still fails\n- #9 ⏸ **held** — [Land](/projects/alpha/tasks/task-003.md) · [r#3](https://github.com/o/r/pull/3) merge held: role session live · Recommend: wait — merge held\n"}
// tests/needs-you-block.test.sh reads NEEDS_OWNER (keep it one JSON line): needs-you-block.sh's block for
// tests/fixtures/needs-you-block/owner-queue.md, the owner's queue of 2026-12-17, and each row's task.
const NEEDS_OWNER = {"rendered": "ℹ️ **Needs you:**\n- #1 👉 **do** — [Ship the web app](/projects/alpha/tasks/task-002-ship-web.md) · Q2: do: deploy the web app to staging once the image is built · Recommend: deploy it — then reply done `done 1`\n- #2 👉 **do** — [Ship the web app](/projects/alpha/tasks/task-002-ship-web.md) · Q3: do: slack post the release note in the team channel · Recommend: post it — then reply done `done 2`\n- #3 👉 **do** — [Rotate keys](/projects/alpha/tasks/task-003-rotate-keys.md) · Rotate the staging API key in the vault · Recommend: do the step — then reply done `done 3`\n- #4 👉 **do** — [Seed the database](/projects/beta/tasks/task-002-seed-db.md) · Load the anonymised fixture set into the staging database · Recommend: do the step — then reply done `done 4`\n- #5 👉 **do** — [Seed the database](/projects/beta/tasks/task-002-seed-db.md) · Q4: do: qa rerun the review after the fixture load · Recommend: rerun the qa review — then reply done `done 5`\n- #6 👉 **do** — [Billing export](/projects/beta/tasks/task-003-billing.md) · Q1: do: session unknown for the export round, check whether it still runs · Recommend: check it — then reply done `done 6`\n- #7 👉 **do** — [Search index](/projects/gamma/tasks/task-002-search.md) · Grant the indexer read access to the archive bucket · Recommend: do the step — then reply done `done 7`\n- #8 👉 **do** — [Search index](/projects/gamma/tasks/task-002-search.md) · Q5: do: deploy the indexer to production after the window · Recommend: deploy it — then reply done `done 8`\n- #9 👉 **do** — [Mail templates](/projects/gamma/tasks/task-003-mail.md) · Upload the signed sender certificate to the mail host · Recommend: do the step — then reply done `done 9`\n- #10 👉 **do** — [Mail templates](/projects/gamma/tasks/task-003-mail.md) · Q3: do: slack post the template preview link for the reviewers · Recommend: post it — then reply done `done 10`\n- #11 👉 **do** — [Status page](/projects/delta/tasks/task-002-status.md) · Point the status page DNS record at the new host · Recommend: do the step — then reply done `done 11`\n- #12 👉 **do** — [Status page](/projects/delta/tasks/task-002-status.md) · Q2: do: deploy the status page after the DNS change settles · Recommend: deploy it — then reply done `done 12`\n- #13 ⛔ **unblock** — [Archive cleanup](/projects/alpha/tasks/task-004-archive.md) · blocked: the archive bucket policy denies the cleanup role \\(403 on DeleteObject\\) · Recommend: unblock — once it clears, else cancel it\n`/loopd:answer projects/alpha/tasks/task-004-archive.md`\n- #14 ⛔ **unblock** — [Quota alerts](/projects/beta/tasks/task-004-quota.md) · blocked: the alert webhook needs a token nobody has issued yet · Recommend: unblock — once it clears, else cancel it\n`/loopd:answer projects/beta/tasks/task-004-quota.md`\n- #15 ⛔ **unblock** — [Theme switch](/projects/delta/tasks/task-003-theme.md) · blocked, no blocker recorded · Recommend: read the task — then unblock or cancel it\n`/loopd:answer projects/delta/tasks/task-003-theme.md`\n- #16 ❓ **answer** — [Region choice](/projects/delta/tasks/task-004-region.md) · Q1: which region hosts the backup bucket · Recommend: none — not given `ans 16`\n- #17 🔀 **merge** — [Login form](/projects/gamma/tasks/task-004-login.md) · [r#8](https://github.com/o/r/pull/8) · ⚠ 2 warnings · Recommend: wait — see the warning `mrg 17`\nOptional (2):\n- #18 👉 **do** — [Draft the FAQ](/projects/alpha/tasks/task-005-faq.md) · start it, or review the deliverable and close it · Recommend: start — a criterion still fails\n- #19 ⏸ **held** — [Land the parser](/projects/beta/tasks/task-005-parser.md) · [r#9](https://github.com/o/r/pull/9) merge held: role session live · Recommend: wait — merge held\n", "rows": [{"id": 1, "verb": "do", "text": "x", "task": "/projects/alpha/tasks/task-002-ship-web.md", "kind": "task"}, {"id": 2, "verb": "do", "text": "x", "task": "/projects/alpha/tasks/task-002-ship-web.md", "kind": "task"}, {"id": 3, "verb": "do", "text": "x", "task": "/projects/alpha/tasks/task-003-rotate-keys.md", "kind": "task"}, {"id": 4, "verb": "do", "text": "x", "task": "/projects/beta/tasks/task-002-seed-db.md", "kind": "task"}, {"id": 5, "verb": "do", "text": "x", "task": "/projects/beta/tasks/task-002-seed-db.md", "kind": "task"}, {"id": 6, "verb": "do", "text": "x", "task": "/projects/beta/tasks/task-003-billing.md", "kind": "task"}, {"id": 7, "verb": "do", "text": "x", "task": "/projects/gamma/tasks/task-002-search.md", "kind": "task"}, {"id": 8, "verb": "do", "text": "x", "task": "/projects/gamma/tasks/task-002-search.md", "kind": "task"}, {"id": 9, "verb": "do", "text": "x", "task": "/projects/gamma/tasks/task-003-mail.md", "kind": "task"}, {"id": 10, "verb": "do", "text": "x", "task": "/projects/gamma/tasks/task-003-mail.md", "kind": "task"}, {"id": 11, "verb": "do", "text": "x", "task": "/projects/delta/tasks/task-002-status.md", "kind": "task"}, {"id": 12, "verb": "do", "text": "x", "task": "/projects/delta/tasks/task-002-status.md", "kind": "task"}, {"id": 13, "verb": "unblock", "text": "x", "task": "/projects/alpha/tasks/task-004-archive.md", "kind": "task"}, {"id": 14, "verb": "unblock", "text": "x", "task": "/projects/beta/tasks/task-004-quota.md", "kind": "task"}, {"id": 15, "verb": "unblock", "text": "x", "task": "/projects/delta/tasks/task-003-theme.md", "kind": "task"}, {"id": 16, "verb": "answer", "text": "x", "task": "/projects/delta/tasks/task-004-region.md", "kind": "task"}, {"id": 17, "verb": "merge", "text": "x", "task": "/projects/gamma/tasks/task-004-login.md", "kind": "task"}, {"id": 18, "verb": "do", "text": "x", "task": "/projects/alpha/tasks/task-005-faq.md", "kind": "task"}, {"id": 19, "verb": "held", "text": "x", "task": "/projects/beta/tasks/task-005-parser.md", "kind": "task"}]}
// The pane's drawing of NEEDS_CONTRACT at the default width: rows as title, detail and token lines, markdown stripped.
const NEEDS_DRAWN = {
  rendered: [
    '#2  ⛔ unblock Blocked',
    '    blocked: the vault token expired',
    '    (401) · Recommend: unblock — once it',
    '    clears, else cancel it',
    '    /loopd:answer projects/p/tasks/u.md',
    '#4  ⛔ unblock Parked',
    '    parked: session gone · r#5 draft ·',
    '    checks fail · r… · Recommend: unblock',
    '    — fresh round on the kept branch',
    '    /loopd:answer projects/p/tasks/k.md',
    '#3  👉 do      Handed',
    '    rotate the key · Recommend: do the',
    '    step — then reply done  done 3',
    '#5  ❓ answer  Ask',
    '    Q1: x · Recommend: y  ans 5',
    '#6  ❓ answer  Open',
    '    Q1: z · Recommend: none — not given',
    '    ans 6',
    '#7  🧰 grant   Tool',
    '    Q2: install the foo CLI · Recommend:',
    '    yes, with brew  ans 7',
    '#9  ❓ answer  Answered',
    '    Q1: w · Recommend: v  ans 9',
    '#8  👀 review  Proj',
    '    D1: SENTINEL-DECISION · Recommend: ok',
    '    ok 8',
    '#10 ✅ prom    A',
    '    refined · Recommend: prom — no flag',
    '    on it  prom 10',
    '#11 ✅ prom    B',
    '    refined · Recommend: wait — deferred',
    '    by grant  prom 11',
    '#12 ✅ prom    C',
    '    refined · Recommend: prom — no flag',
    '    on it  prom 12',
    '#13 ✅ prom    D',
    '    unverified · refined · Recommend:',
    '    wait — unverified  prom 13',
    '#20 🔀 merge   M',
    '    r#3 · ⚠ 1 warning · Recommend: mrg —',
    '    cleared for merge  mrg 20',
    'gh pr merge 3 --repo o/r --squash',
    '--match-head-commit',
    '0123456789abcdef0123456789abcdef01234567',
    '#21 🔀 merge   W',
    '    r#4 · ⚠ 1 warning · Recommend: wait —',
    '    see the warning  mrg 21',
    '#30 🏁 close   Proj',
    '    all tasks terminal · Recommend: cls —',
    '    project finished  cls 30',
    ' ',
    'All items at once, with the',
    'recommendations: ans 5 7 9; ok 8; prom 10',
    '12; mrg 20',
    ' ',
    'OPTIONAL (2)',
    '#24 👉 do      Gated · Recommend: start',
    '#25 ⏸  held    Held · Recommend: wait',
  ].join('\n') + '\n',
  shown: [
    '#2  ⛔ unblock Blocked',
    '    blocked: the vault token expired',
    '    (401) · Recommend: unblock — once it',
    '    clears, else cancel it',
    '    /loopd:answer projects/p/tasks/u.md',
    '#4  ⛔ unblock Parked',
    '    parked: session gone · r#5 draft ·',
    '    checks fail · r… · Recommend: unblock',
    '    — fresh round on the kept branch',
    '    /loopd:answer projects/p/tasks/k.md',
    '#3  👉 do      Handed',
    '    rotate the key · Recommend: do the',
    '    step — then reply done  done 3',
    '#5  ❓ answer  Ask',
    '    Q1: x · Recommend: y  ans 5',
    '#6  ❓ answer  Open',
    '    Q1: z · Recommend: none — not given',
    '    ans 6',
    '#7  🧰 grant   Tool',
    '    Q2: install the foo CLI · Recommend:',
    '    yes, with brew  ans 7',
    '#8  👀 review  Proj',
    '    D1: SENTINEL-DECISION · Recommend: ok',
    '    ok 8',
    '#10 ✅ prom    A',
    '    refined · Recommend: prom — no flag',
    '    on it  prom 10',
    '#11 ✅ prom    B',
    '    refined · Recommend: wait — deferred',
    '    by grant  prom 11',
    '#12 ✅ prom    C',
    '    refined · Recommend: prom — no flag',
    '    on it  prom 12',
    '#13 ✅ prom    D',
    '    unverified · refined · Recommend:',
    '    wait — unverified  prom 13',
    '#20 🔀 merge   M',
    '    r#3 · ⚠ 1 warning · Recommend: mrg —',
    '    cleared for merge  mrg 20',
    'gh pr merge 3 --repo o/r --squash',
    '--match-head-commit',
    '0123456789abcdef0123456789abcdef01234567',
    '#21 🔀 merge   W',
    '    r#4 · ⚠ 1 warning · Recommend: wait —',
    '    see the warning  mrg 21',
    '#30 🏁 close   Proj',
    '    all tasks terminal · Recommend: cls —',
    '    project finished  cls 30',
    '#31 👉 do      restart the stuck runner',
    '    Recommend: go — nobody else can go 31',
    ' ',
    'All items at once, with the',
    'recommendations: ans 5 7; ok 8; prom 10',
    '12; mrg 20',
    ' ',
    'OPTIONAL (2)',
    '#24 👉 do      Gated · Recommend: start',
    '#25 ⏸  held    Held · Recommend: wait',
  ].join('\n') + '\n',
}
const WIDE = { ...PANE, props: { ...PANE.props, bodyColumns: 400 } }
const DRAW_W = { ...PANE, props: { ...PANE.props, bodyColumns: 45 } }
// NEEDS YOU's rows: from the line after its heading's blank to the blank above the buttons' rule.
function needSection(rows: string[]): string[] {
  const rest = rows.slice(rows.findIndex(r => r.startsWith('NEEDS YOU')) + 2)
  return rest.slice(0, rest.findIndex(r => /^─+$/.test(r)) - 1)
}
const needLines = (rows: string[]) => needSection(rows).join('\n') + '\n'
const strip = (s: string) => s.replace(/\[((?:\\.|[^\]\\])*)\]\([^)\s]*\)/g, '$1').replace(/\\(.)/g, '$1').replace(/\*\*|`/g, '')

test('NEEDS YOU contract: a rendering no older than AWAITING.md is drawn as NEEDS_DRAWN', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: NEEDS_PARITY.awaiting_items, awaiting_all: NEEDS_PARITY.awaiting_all }, true, { ...FIXTURE_COUNTS, need_you: 12 })
  w.files.set(AWAITING_MD, { text: '', mtimeMs: 2000 })
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'core', rendered: NEEDS_CONTRACT.rendered }), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(needLines(rows)).toBe(NEEDS_DRAWN.rendered)
  expect(rows.filter(r => r.startsWith('All items at once')).length).toBe(1)
  await ui.unmount()
})

test('NEEDS YOU optional: the Optional group is drawn, and no badge or heading counts it', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: NEEDS_OPTIONAL.awaiting_items }, true, { ...FIXTURE_COUNTS, need_you: NEEDS_OPTIONAL.need_you })
  w.files.set(AWAITING_MD, { text: '', mtimeMs: 2000 })
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'core', rendered: NEEDS_OPTIONAL.rendered }), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...WIDE, surface: 'terminal' })
  const rows = await rowsOf(ui)
  expect(needOf(rows, 'alpha')).toBe('1')
  expect(countOf(rows, 'NEEDS YOU')).toBe('1')
  expect(needLines(rows)).toBe(['#12 ✅ prom Ship it', '    refined · Recommend: prom — no flag on it  prom 12', ' ', 'OPTIONAL (2)',
    '#7  👉 do   Ask · Recommend: start', '#9  ⏸  held Land · Recommend: wait'].join('\n') + '\n')
  await ui.unmount()
})

test('NEEDS YOU contract: an absent, older or unparseable AWAITING.json draws no row, only where to print them; either renderer\'s block is drawn', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: NEEDS_PARITY.awaiting_items, awaiting_all: NEEDS_PARITY.awaiting_all }, true, { ...FIXTURE_COUNTS, need_you: 4 })
  w.files.set(AWAITING_MD, { text: '', mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  const drawn = async () => {
    await ui.press({ key: 'refresh' })
    return needLines(await rowsOf(ui))
  }
  const none = ROWS_HINT + '\n'
  expect(await drawn()).toBe(none)
  const core = JSON.stringify({ renderer: 'core', rendered: NEEDS_CONTRACT.rendered })
  w.files.set(AWAITING_JSON, { text: core, mtimeMs: 1999 })
  expect(await drawn()).toBe(none)
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', rendered: NEEDS_CONTRACT.rendered }), mtimeMs: 2001 })
  expect(await drawn()).toBe(NEEDS_DRAWN.rendered)
  w.files.set(AWAITING_JSON, { text: 'not json', mtimeMs: 2002 })
  expect(await drawn()).toBe(none)
  w.files.set(AWAITING_JSON, { text: core, mtimeMs: 2003 })
  expect(await drawn()).toBe(NEEDS_DRAWN.rendered)
  w.files.set(AWAITING_MD, { text: '', mtimeMs: 2004 })
  expect(await drawn()).toBe(none)
  await ui.unmount()
})

test('NEEDS YOU contract: the block needs-you-block.sh last printed is drawn, its --extra item in and its answered row out', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: NEEDS_PARITY.awaiting_items }, true, { ...FIXTURE_COUNTS, need_you: 15 })
  w.files.set(AWAITING_MD, { text: '', mtimeMs: 2000 })
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', ...NEEDS_CONTRACT }), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  const said = needLines(await rowsOf(ui))
  expect(said).toBe(NEEDS_DRAWN.shown)
  expect(said).toContain('#31 👉 do      restart the stuck runner\n    Recommend: go — nobody else can go 31')
  expect([NEEDS_CONTRACT.rendered.includes('- #9 '), NEEDS_DRAWN.rendered.includes('#9 '), said.includes('#9 ')]).toEqual([true, true, false])
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', rendered: NEEDS_CONTRACT.rendered }), mtimeMs: 2001 })
  await ui.press({ key: 'refresh' })
  expect(needLines(await rowsOf(ui))).toBe(NEEDS_DRAWN.rendered)
  await ui.unmount()
})

// tests/core/test_awaiting.py holds the same table over contract.json; tests/needs-you-block.test.sh compares the two.
for (const [kind, id, ask, recommendation, reply] of [
  ['do', 3, 'rotate the key', 'do the step — then reply done', '`done 3`'],
  ['prom', 10, 'refined', 'prom — no flag on it', '`prom 10`'],
  ['ans', 5, 'Q1: x', 'y', '`ans 5`'],
  ['mrg', 20, '[r#3](https://github.com/o/r/pull/3) · ⚠ 1 warning', 'mrg — cleared for merge', '`mrg 20`'],
  ['grant', 7, 'Q2: install the foo CLI', 'yes, with brew', '`ans 7`'],
] as const) {
  test('NEEDS YOU contract: a ' + kind + ' row carries the ask, recommendation and reply token needs-you-block.sh prints', ONLY, async ($, on) => {
    const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: 15 })
    w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', rendered: NEEDS_CONTRACT.rendered }), mtimeMs: 2000 })
    stubs(on, w)
    mock.clock(on, { now: GENERATED })
    await open($)
    const ui = await $.ui.mount({ ...WIDE, surface: 'terminal' })
    const source = NEEDS_CONTRACT.rendered.split('\n').find(l => l.startsWith('- #' + id + ' '))!
    expect(source).toContain(' · ' + ask + ' · Recommend: ' + recommendation + ' ')
    const lines = needSection(await rowsOf(ui))
    const at = lines.findIndex(l => l.startsWith('#' + id + ' '))
    expect(lines[at]).toEndWith(' ' + /— \[([^\]]*)\]/.exec(source)![1])
    expect(lines[at + 1]).toStartWith('    ' + strip(ask + ' · Recommend: ' + recommendation) + ' ')
    expect(lines[at + 1]).toEndWith('  ' + strip(reply))
    expect(lines[at + 1]).not.toMatch(/\*\*|`|\]\(/)
    await ui.unmount()
  })
}

test('NEEDS YOU owner queue: each counted row draws its whole ask in at most three detail lines; every row names its project beside its task id; a do row its own done token, a run of one task\'s do rows its title once; no all-at-once line, as the block has none', ONLY, async ($, on) => {
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: 17 })
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', ...NEEDS_OWNER }), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  const lines = needSection(await rowsOf(ui))
  const want = NEEDS_OWNER.rows.map(r => /^\/projects\/([^/]+)\/tasks\/task-(\d+)-/.exec(r.task)!).map(m => m[1] + '/t' + m[2])
  const starts = lines.flatMap((l, i) => /^[a-z]+\/t\d+ /.test(l) ? [i] : [])
  expect(starts.map(i => lines[i]!.split(' ')[0])).toEqual(want)
  const counted = NEEDS_OWNER.rendered.split('\n').filter(l => l.startsWith('- #')).slice(0, 17)
  counted.forEach((src, k) => {
    const ask = strip(/\) · (.*?) · (?:⚠ \d+ warnings? · )?Recommend: /.exec(src)![1]!)
    const under = lines.slice(starts[k]! + 1, starts[k + 1])
    const cmd = under.findIndex(l => l.trim().startsWith('/loopd:answer'))
    const detail = (cmd < 0 ? under : under.slice(0, cmd)).filter(l => l.startsWith('    '))
    expect(detail.length).toBeLessThanOrEqual(3)
    expect(ask).not.toContain('…')
    expect(detail.map(l => l.trim()).join(' ')).toContain(ask)
    const id = /^- #(\d+) /.exec(src)![1]!
    if (/ \*\*do\*\* /.test(src)) expect(lines.filter(l => l.endsWith(' done ' + id)).length).toBe(1)
  })
  expect(lines.filter(l => / done \d+$/.test(l)).length).toBe(12)
  for (const title of ['Ship the web app', 'Seed the database', 'Search index', 'Mail templates', 'Status page']) {
    expect(lines.filter(l => l.includes(title)).length).toBe(1)
  }
  expect(lines.some(l => l.startsWith('All items at once'))).toBe(false)
  expect(NEEDS_OWNER.rendered).not.toContain('All items at once')
  await ui.unmount()
})

const needDrawn = async ($: any, on: any, rendered: string, bodyColumns = 45): Promise<string[]> => {
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: 15 })
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', rendered }), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns }, surface: 'terminal' })
  const rows = needSection(await rowsOf(ui))
  await ui.unmount()
  return rows
}

test('NEEDS YOU drawn: a line the parser does not match is drawn stripped, never dropped', ONLY, async ($, on) => {
  const block = ['ℹ️ **Needs you:**', '- ✅ **prom** — [Ship it](/p/t.md) · refined', '- #31 👉 **do** — restart `stuck` · Recommend: go `go 31`',
    '  > criteria: 1 ✗ \\[x\\]', 'Nothing needs you.'].join('\n') + '\n'
  expect(await needDrawn($, on, block)).toEqual(['- ✅ prom — Ship it · refined', '#31 👉 do restart stuck', '    Recommend: go  go 31', '  > criteria: 1 ✗ [x]', 'Nothing needs you.'])
})

test('NEEDS YOU drawn: the verb and title columns align across two-column and one-column glyphs, counted and optional rows', ONLY, async ($, on) => {
  const r = (id: number, g: string, v: string, t: string) => `- #${id} ${g} **${v}** — [${t}](/p/${id}.md) · x · Recommend: y \`ans ${id}\``
  const block = [r(3, '👉', 'do', 'Do'), r(5, '❓', 'answer', 'Ask'), r(12, '⛔', 'unblock', 'Stop'),
    '- #40 ⏸ **waits** — [Wait](/p/40.md) · waits on [t](/p/t.md) · Recommend: none — not given',
    'Optional (1):', '- #41 ⏸ **held** — [Held](/p/41.md) · merge held · Recommend: wait — merge held'].join('\n') + '\n'
  const titles = (await needDrawn($, on, block)).filter(l => /^(#|OPTIONAL)/.test(l))
  expect(titles).toEqual(['#3  👉 do      Do', '#5  ❓ answer  Ask', '#12 ⛔ unblock Stop', '#40 ⏸  waits   Wait', 'OPTIONAL (1)', '#41 ⏸  held    Held · Recommend: wait'])
})

const NEED_LONG = ['ℹ️ **Needs you:**',
  '- #20 🔀 **merge** — [Fix the needs-you pane so every row fits in three lines](/p/m.md) · [r#3](https://github.com/o/r/pull/3) · a deploy run is in progress on main and merging cancels it · ⚠ 2 warnings · Recommend: wait — see the warning `mrg 20`',
  '`gh pr merge 3 --repo o/r --squash --match-head-commit 0123456789abcdef0123456789abcdef01234567`',
  'Optional (1):', '- #24 👉 **do** — [Start the gated research task once its inputs land](/p/r.md) · start it · Recommend: start'].join('\n') + '\n'
for (const [body, want] of [
  [45, [
    '#20 🔀 merge Fix the needs-you pane so e…',
    '    r#3 · a deploy run is in progress on',
    '    main and merging cancels it · ⚠ 2',
    '    warnings · Recommend: wait…  mrg 20',
    'gh pr merge 3 --repo o/r --squash',
    '--match-head-commit',
    '0123456789abcdef0123456789abcdef01234567',
    ' ',
    'OPTIONAL (1)',
    '#24 👉 do    Start th… · Recommend: start',
  ]],
  [53, [
    '#20 🔀 merge Fix the needs-you pane so every row…',
    '    r#3 · a deploy run is in progress on main and',
    '    merging cancels it · ⚠ 2 warnings ·',
    '    Recommend: wait — see the warning  mrg 20',
    '    gh pr merge 3 --repo o/r --squash',
    '    --match-head-commit',
    '    0123456789abcdef0123456789abcdef01234567',
    ' ',
    'OPTIONAL (1)',
    '#24 👉 do    Start the gated… · Recommend: start',
  ]],
] as [number, string[]][]) {
  test('NEEDS YOU drawn at ' + (body - 4) + ' columns: the title is cut, then the reason, then the ask; the warnings, Recommend: and token never; the command wraps whole', ONLY, async ($, on) => {
    expect(await needDrawn($, on, NEED_LONG, body)).toEqual(want)
  })
}

const NEED_CLICKS = ['ℹ️ **Needs you:**',
  '- #5 ❓ **answer** — [Pick the format](/p/q.md) · Q1: see https://example.com/counted first · Recommend: csv `ans 5`',
  '- #3 👉 **do** — [Handed](/p/h.md) · rotate the key · Recommend: do its jobs · then answer Q2 `done`',
  '- #31 👉 **do** — restart the stuck runner on the build host · Recommend: go — nobody else can `go 31`',
  'All items at once, with the recommendations: `ans 5; prom 10-12 14-16 18-20 22-24`',
  'Optional (2):',
  '- #24 👉 **do** — [Read the live tick time](/p/r.md) · see https://example.com/optional, then start · Recommend: start — a criterion still fails',
  '- #25 ⏸ **held** — [Land the parser](/p/l.md) · merge held · Recommend: wait — merge held `ok 25`'].join('\n') + '\n'
const needPane = async ($: any, on: any, rendered: string) => {
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: 3 })
  let mtimeMs = 2000
  const put = (text: string) => w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash', rendered: text }), mtimeMs: mtimeMs++ })
  put(rendered)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const got = copies(on)
  await open($)
  const ui = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  const redraw = async (text: string, at: any = ui) => { put(text); await at.press({ key: 'refresh' }); return needSection(await rowsOf(at)) }
  return { w, got, ui, redraw }
}

test('NEEDS YOU heading: only a first line equal to the block heading is dropped', ONLY, async ($, on) => {
  const row = '- #12 ✅ **prom** — [Ship it](/p/t.md) · refined `prom 12`', one = ['#12 ✅ prom Ship it', '    refined  prom 12']
  const { ui, redraw } = await needPane($, on, 'ℹ️ **Needs you:**\n' + row + '\n')
  expect(needSection(await rowsOf(ui))).toEqual(one)
  expect(await redraw('Nothing needs you.\n')).toEqual(['Nothing needs you.'])
  expect(await redraw(row + '\nℹ️ **Needs you:**\n')).toEqual([...one, 'ℹ️ Needs you:'])
  expect(await redraw('ℹ️ **Needs you:** two\n' + row + '\n')).toEqual(['ℹ️ Needs you: two', ...one])
  await ui.unmount()
})

test('NEEDS YOU optional: a URL in the ask is drawn whole, outside every button, as on a counted row', ONLY, async ($, on) => {
  const { ui, redraw } = await needPane($, on, NEED_CLICKS)
  await ui.unmount()
  for (const bodyColumns of [45, 53, 100]) {
    const at = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns }, surface: 'terminal' })
    const rows = needSection(await rowsOf(at))
    for (const url of ['https://example.com/counted', 'https://example.com/optional']) {
      expect([bodyColumns, url, rows.filter(r => r.includes(url)).length]).toEqual([bodyColumns, url, 1])
      expect((await at.findAll({ type: 'Button' })).filter((b: any) => b.text.includes(url)).length).toBe(0)
    }
    expect(rows[rows.findIndex(r => r.startsWith('#24 ')) + 1]).toBe('    https://example.com/optional')
    await at.unmount()
  }
  // A URL the block already cut opens nothing, and one whole on the title line is drawn once.
  const opt = (id: number, rest: string) => `- #${id} 👉 **do** — ${rest} · Recommend: y`
  const again = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  expect(await redraw(['ℹ️ **Needs you:**', 'Optional (2):', opt(1, '[T](/p/1.md) · https://example.com/cut…'), opt(2, 'https://e.co/x')].join('\n') + '\n', again))
    .toEqual(['OPTIONAL (2)', '#1 👉 do T · Recommend: y', '#2 👉 do https://e.co/x · Recommend: y'])
  await again.unmount()
})

test('NEEDS YOU drawn: a row with no link draws its id muted and its token last; the words past its title line lead the ask', ONLY, async ($, on) => {
  const { ui } = await needPane($, on, NEED_CLICKS)
  const rows = needSection(await rowsOf(ui)), at = rows.findIndex(r => r.includes('#31 '))
  expect(rows.slice(at, at + 3)).toEqual(['#31 👉 do     restart the stuck runner on', '    the build host · Recommend: go —', '    nobody else can  go 31'])
  const ids = (await ui.findAll({ type: 'Text' })).filter((el: any) => /^#\d+ *$/.test(el.text)).map((el: any) => [el.text.trim(), el.props.color])
  expect(ids).toEqual(['#5', '#3', '#31', '#24', '#25'].map(id => [id, '#6c7488']))
  await ui.unmount()
})

test('NEEDS YOU click: a counted row copies its reply token, the all-at-once line its whole span; an optional row and a row with no token copy nothing', ONLY, async ($, on) => {
  const { w, got, ui, redraw } = await needPane($, on, NEED_CLICKS)
  const presses = async () => {
    const out: [string, string][] = []
    for (const b of (await ui.findAll({ type: 'Button' })).filter((b: any) => String(b.key).startsWith('copy-need-'))) {
      const text = b.text.trim()
      got.length = 0
      await ui.press({ key: b.key })
      expect(got.map((g: any) => g.surface)).toEqual(['terminal'])
      out.push([text, got[0].text])
    }
    return out
  }
  const all = 'ans 5; prom 10-12 14-16 18-20 22-24'
  // Only the token and the span are buttons: a title, an ask and the words before the span copy nothing.
  expect(await presses()).toEqual([['ans 5', 'ans 5'], ['go 31', 'go 31'], ['ans 5; prom 10-12 14-16', all], ['18-20 22-24', all]])
  expect((await footer(ui))[0]).toStartWith('copied: ans 5; prom')
  expect(w.submitted).toEqual([])
  expect((await redraw('All items at once, with the recommendations: `rm 1; prom 2`\n')).length).toBeGreaterThan(0)
  expect(await presses()).toEqual([])
  await ui.unmount()
})

// AWAITING.json's `rows` beside the block: each row's `task`, which labels it on the pane and is what its label copies.
const NEED_TASKS = {
  renderer: 'bash',
  rendered: ['ℹ️ **Needs you:**',
    '- #764 ✅ **prom** — [Ship it](/projects/alpha/tasks/task-078-ship-it.md) · refined · Recommend: prom `prom 764`',
    '- #765 🏁 **close** — [Alpha](/projects/alpha/project.md) · all tasks terminal · Recommend: cls `cls 765`',
    '- #766 👉 **do** — restart the runner · Recommend: go `go 766`',
    '- #768 ❓ **answer** — [Odd](/projects/alpha/tasks/odd.md) · Q1: y · Recommend: z `ans 768`',
    'All items at once, with the recommendations: `prom 764`',
    'Optional (1):',
    '- #767 ⏸ **held** — [Land](/projects/beta/tasks/task-009-land.md) · merge held · Recommend: wait'].join('\n') + '\n',
  rows: [
    { id: 764, verb: 'prom', text: 'x', task: '/projects/alpha/tasks/task-078-ship-it.md', kind: 'task', reply: 'prom 764' },
    { id: 765, verb: 'close', text: 'x', task: '/projects/alpha/project.md', kind: 'project', reply: 'cls 765' },
    { id: 766, verb: 'do', text: 'x', reply: 'go 766' },
    { id: 768, verb: 'answer', text: 'x', task: '/projects/../tasks/task-001-odd.md', kind: 'task', reply: 'ans 768' },
    { id: 767, verb: 'held', text: 'x', task: '/projects/beta/tasks/task-009-land.md', kind: 'task', optional: true },
  ],
}
const needTaskPane = async ($: any, on: any) => {
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: 4 })
  w.files.set(AWAITING_JSON, { text: JSON.stringify(NEED_TASKS), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const got = copies(on)
  await open($)
  const ui = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  return { w, got, ui }
}

test('NEEDS YOU label: a row is labelled <slug>/t<nnn> from its task file, counted or optional; a project row by its slug; no task or an unsafe path keeps #<id>', ONLY, async ($, on) => {
  const { ui } = await needTaskPane($, on)
  expect(needSection(await rowsOf(ui))).toEqual([
    'alpha/t078 ✅ prom   Ship it',
    '    refined · Recommend: prom  prom 764',
    'alpha      🏁 close  Alpha',
    '    all tasks terminal · Recommend: cls',
    '    cls 765',
    '#766       👉 do     restart the runner',
    '    Recommend: go  go 766',
    '#768       ❓ answer Odd',
    '    Q1: y · Recommend: z  ans 768',
    ' ',
    'All items at once, with the',
    'recommendations: prom 764',
    ' ',
    'OPTIONAL (1)',
    'beta/t009  ⏸  held   Land',
  ])
  await ui.unmount()
})

test('NEEDS YOU click: only a label and a command are buttons; <slug>/t<nnn> copies <slug>/<task file stem>, a project label its slug, a token or the span itself', ONLY, async ($, on) => {
  const { w, got, ui } = await needTaskPane($, on)
  const out: [string, string][] = []
  for (const b of (await ui.findAll({ type: 'Button' })).filter((b: any) => String(b.key).startsWith('copy-need-'))) {
    got.length = 0
    await ui.press({ key: b.key })
    out.push([b.text, got[0].text])
  }
  expect(out).toEqual([
    ['alpha/t078', 'alpha/task-078-ship-it'], ['prom 764', 'prom 764'], ['alpha', 'alpha'], ['cls 765', 'cls 765'],
    ['go 766', 'go 766'], ['ans 768', 'ans 768'], ['prom 764', 'prom 764'], ['beta/t009', 'beta/task-009-land'],
  ])
  expect(await footer(ui)).toEqual(['copied: beta/task-009-land'])
  expect(w.submitted).toEqual([])
  await ui.unmount()
})

test('NEEDS YOU label: a slug too wide for the label column is cut, which stays inside the width; every row takes that column; its copy stays whole', ONLY, async ($, on) => {
  const slug = 'a-project-slug-far-too-long-for-the-pane'
  const w = world(SNAP, true, { ...FIXTURE_COUNTS, need_you: 3 })
  w.files.set(AWAITING_JSON, { text: JSON.stringify({ renderer: 'bash',
    rendered: ['ℹ️ **Needs you:**',
      '- #764 ✅ **prom** — [Ship it](/projects/alpha/tasks/task-078-ship-it.md) · refined · Recommend: prom `prom 764`',
      `- #765 🏁 **close** — [Long project title here](/projects/${slug}/project.md) · all tasks terminal · Recommend: cls \`cls 765\``,
      '- #766 👉 **do** — restart the runner · Recommend: go `go 766`'].join('\n') + '\n',
    rows: [{ id: 764, verb: 'prom', text: 'x', task: '/projects/alpha/tasks/task-078-ship-it.md' },
      { id: 765, verb: 'close', text: 'x', task: `/projects/${slug}/project.md`, kind: 'project' }, { id: 766, verb: 'do', text: 'x' }] }), mtimeMs: 2000 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  const got = copies(on)
  await open($)
  const ui = await $.ui.mount({ ...DRAW_W, surface: 'terminal' })
  const rows = needSection(await rowsOf(ui))
  expect(rows).toEqual([
    'alpha/t078       ✅ prom  Ship it',
    '    refined · Recommend: prom  prom 764',
    'a-project-slug-… 🏁 close Long project t…',
    '    all tasks terminal · Recommend: cls',
    '    cls 765',
    '#766             👉 do    restart the',
    '    runner · Recommend: go  go 766',
  ])
  for (const r of rows) expect(cols(r) + (r.match(/[✅🏁👉]/gu) ?? []).length).toBeLessThanOrEqual(41)
  const keys = (await ui.findAll({ type: 'Button' })).filter((b: any) => b.text === 'a-project-slug-…').map((b: any) => String(b.key))
  expect(keys.length).toBe(1)
  await ui.press({ key: keys[0] ?? '' })
  expect(got.map((g: any) => g.text)).toEqual([slug])
  await ui.unmount()
})

test('NEEDS YOU colour: the all-at-once span takes a reply token\'s colour, the words before it the text colour', ONLY, async ($, on) => {
  const { ui } = await needTaskPane($, on)
  const texts = await ui.findAll({ type: 'Text' })
  const colour = (t: string) => texts.filter((el: any) => el.text === t && el.props.color !== undefined).map((el: any) => el.props.color)
  expect([colour('prom 764'), colour('go 766'), colour('All items at once, with the'), colour('recommendations: ')])
    .toEqual([['#06969A', '#06969A'], ['#06969A'], ['text'], ['text']])
  await ui.unmount()
})

test('NEEDS YOU click: a row with no token whose text ends in another row\'s token, or in no reply verb, copies nothing', ONLY, async ($, on) => {
  const { got, ui, redraw } = await needPane($, on, NEED_CLICKS)
  const texts = async () => (await ui.findAll({ type: 'Button' })).filter((b: any) => String(b.key).startsWith('copy-need-')).length
  for (const row of ['- #13 👀 **review** — [Land it](/p/t.md) · ready · Recommend: first reply `prom 12`',
    '- #13 👉 **do** — restart it, then reply `prom 12`', '- #13 👀 **review** — [Land it](/p/t.md) · ready · Recommend: see `step 13`',
    '- #1 👀 **review** — [Land it](/p/t.md) · ready · Recommend: first reply `prom 12`']) {
    const rows = await redraw('ℹ️ **Needs you:**\n' + row + '\n')
    expect([row, rows.join(' ').replace(/ +/g, ' ').includes(row.includes('step') ? 'step 13' : 'prom 12'), await texts()]).toEqual([row, true, 0])
  }
  await redraw('ℹ️ **Needs you:**\n- #13 👀 **review** — [Land it](/p/t.md) · after `prom 12` · Recommend: ok `ok 13`\n')
  await ui.press({ key: 'copy-need-1' })
  expect(got.map((g: any) => g.text)).toEqual(['ok 13'])
  await ui.unmount()
})

test('NEEDS YOU drawn: a counted row with no link draws a URL too wide for its title line whole, outside every button', ONLY, async ($, on) => {
  const url = 'https://github.com/example/loopd/pull/852'
  const { ui, redraw } = await needPane($, on, `ℹ️ **Needs you:**\n- #31 👉 **do** — ${url} · Recommend: go \`go 31\`\n`)
  expect(needSection(await rowsOf(ui))).toEqual(['#31 👉 do ', url, '    Recommend: go  go 31'])
  expect(await redraw(`- #31 👉 **do** — merge ${url}, then restart the runner · Recommend: go \`go 31\`\n`))
    .toEqual(['#31 👉 do merge then restart the runner', url, '    Recommend: go  go 31'])
  expect((await ui.findAll({ type: 'Button' })).filter((b: any) => b.text.includes('https://')).length).toBe(0)
  await ui.unmount()
})

test('NEEDS YOU drawn: past three optional rows the rest fold into one line, a held row among them', ONLY, async ($, on) => {
  const o = (id: number, g: string, v: string) => `- #${id} ${g} **${v}** — [T${id}](/p/${id}.md) · x · Recommend: y`
  const block = ['ℹ️ **Needs you:**', 'Optional (5):', o(1, '👉', 'do'), o(2, '⏸', 'held'), o(3, '👉', 'do'), o(4, '⏸', 'held'), o(5, '👉', 'do')].join('\n') + '\n'
  expect(await needDrawn($, on, block)).toEqual([
    'OPTIONAL (5)',
    '#1 👉 do   T1 · Recommend: y',
    '#2 ⏸  held T2 · Recommend: y',
    '#3 👉 do   T3 · Recommend: y',
    '+2 more · /loopd:whats-up',
  ])
})

test('NEEDS YOU drawn: a long ask is cut in one pass, its work bounded by the ask length', ONLY, async ($, on) => {
  const ask = Array.from({ length: 600 }, (_, i) => 'w' + i).join(' ')
  const t0 = performance.now()
  const drawn = await needDrawn($, on, `- #3 👉 **do** — [Hand](/p/h.md) · ${ask} · Recommend: do its jobs · then answer Q2 \`done\`\n`)
  expect(drawn.slice(1)).toEqual(['   w0 w1 w2 w3 w4 w5 w6 w7 w8 w9 w10 w11', '   w12 w13 w14 w15 w16 w17… · Recommend:', '   do its jobs  then answer Q2 done'])
  expect(performance.now() - t0).toBeLessThan(1000)
})

test('NEEDS YOU drawn at 41 columns: a long warning, Recommend and token keep three detail lines; the reason is cut before the ask, the token and command never', ONLY, async ($, on) => {
  const block = ['ℹ️ **Needs you:**',
    '- #21 🔀 **merge** — [W](/p/w.md) · [r#4](https://github.com/o/r/pull/4) · ⚠ 12 warnings · Recommend: wait — the deploy on main is still running and merging now cancels the run `mrg 21`',
    '`gh pr merge 4 --repo o/r --squash --match-head-commit 0123456789abcdef0123456789abcdef01234567`'].join('\n') + '\n'
  expect(await needDrawn($, on, block)).toEqual([
    '#21 🔀 merge W',
    '    r#4 · ⚠ 12 warnings · Recommend: wait',
    '    — the deploy on main is still running',
    '    and merging now cancels the r… mrg 21',
    'gh pr merge 4 --repo o/r --squash',
    '--match-head-commit',
    '0123456789abcdef0123456789abcdef01234567',
  ])
})

test('NEEDS YOU drawn: an optional row with a long Recommend drops it on its one line before its title falls below a readable width', ONLY, async ($, on) => {
  const block = ['ℹ️ **Needs you:**', 'Optional (1):',
    '- #24 👉 **do** — [Start the gated research task](/p/r.md) · start it · Recommend: start it once the vendor sends the signed inputs — a criterion fails'].join('\n') + '\n'
  expect(await needDrawn($, on, block)).toEqual(['OPTIONAL (1)', '#24 👉 do Start the gated research task'])
})

test('NEEDS YOU drawn: the fold skips its rows and their notes, and draws a later line after it', ONLY, async ($, on) => {
  const o = (id: number) => `- #${id} 👉 **do** — [T${id}](/p/${id}.md) · x · Recommend: y`
  const block = ['ℹ️ **Needs you:**', 'Optional (5):', o(1), o(2), o(3), o(4), '  > note under 4', o(5), 'Later line.'].join('\n') + '\n'
  expect(await needDrawn($, on, block)).toEqual([
    'OPTIONAL (5)', '#1 👉 do T1 · Recommend: y', '#2 👉 do T2 · Recommend: y', '#3 👉 do T3 · Recommend: y',
    '+2 more · /loopd:whats-up', 'Later line.',
  ])
})

test('DECISIONS: an older snapshot with no decision key counts one per item', ONLY, async ($, on) => {
  const w = world({ ...SNAP, awaiting_items: ten.map(({ decision, ...rest }) => rest) }, true, { ...FIXTURE_COUNTS, need_you: 10 })
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  expect(needOf(await rowsOf(ui), 'alpha')).toBe('10')
  await ui.unmount()
})

// ---------------------------------------------------------------- the ground
const DARK_SET = ['#06969A', '#33658A', '#5ea2ff', '#6c7488', '#76d6a4', '#86BBD8', '#9A348E', '#DA627D', '#FCA17D', '#ff7ac2', 'text']
const coloursOf = async (ui: any) =>
  [...new Set<string>((await ui.findAll({ type: 'Text' })).map((el: any) => el.props.color).filter((c: unknown) => c !== undefined))].sort()

test('DESKTOP: the Projects view draws theme keys the desktop paints per appearance, whatever /theme names; the terminal keeps the dark hex', ONLY, async ($, on) => {
  stubs(on, world(SNAP))
  let theme = 'custom:loopd:loopd-light'
  on('settings.read', () => ({ value: { theme } }))
  mock.clock(on, { now: GENERATED + 3 * 60000 })
  await open($)
  const desk = await $.ui.mount({ ...NARROW, surface: 'desktop' })
  expect(await coloursOf(desk)).toEqual(['claude', 'error', 'inactive', 'subtle', 'success', 'suggestion', 'text'])
  expect((await desk.findAll({ type: 'Text' })).some((el: any) => el.props.backgroundColor)).toBe(false)
  await desk.unmount()
  theme = 'custom:loopd:loopd'
  const term = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  expect(await coloursOf(term)).toEqual(DARK_SET)
  await term.unmount()
})

test('DESKTOP: the Metrics view drops the slate band and its white; its figures take the theme text', ONLY, async ($, on) => {
  stubs(on, metricsWorld())
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'desktop' })
  await ui.press({ key: 'view-metrics' })
  const bands = [...new Set((await ui.findAll({ type: 'Box' })).map((el: any) => el.props.backgroundColor).filter(Boolean))]
  expect(bands).toEqual(['transparent'])
  expect((await coloursOf(ui)).filter((c: string) => c.startsWith('#') && !['#5ea2ff', '#ff7ac2'].includes(c))).toEqual([])
  await ui.unmount()
})

const svgsOf = async (ui: any) => (await ui.findAll({ type: 'Svg' })).map((el: any) => el.props)
const glyphMark = async (ui: any) => (await ui.findAll({ type: 'Text' })).some((el: any) => el.text === '▄')
const BARE = { ...NARROW, props: { ...NARROW.props, bodyColumns: 0 } }

test('MARK: the desktop draws LOGO_ROWS as one Svg, the brand line and rule beside it ending where the terminal\'s do; other surfaces draw the glyph rows', ONLY, async ($, on) => {
  stubs(on, metricsWorld())
  mock.clock(on, { now: GENERATED })
  await open($)
  const header = async (ui: any) => (await ui.findAll({ type: 'Text' })).map((el: any) => el.text).filter((t: string) => t.startsWith('loopd v') || /^─+$/.test(t)).slice(0, 2)
  const cells = LOGO.join('').replace(/ /g, '').length
  for (const mount of [NARROW, BARE]) {
    const term = await $.ui.mount({ ...mount, surface: 'terminal' })
    const want = await header(term)
    await term.unmount()
    for (const metrics of [false, true]) {
      const desk = await $.ui.mount({ ...mount, surface: 'desktop' })
      if (metrics) await desk.press({ key: 'view-metrics' })
      const [svg, ...more] = await svgsOf(desk)
      expect([more.length, svg.alt, await glyphMark(desk)]).toEqual([0, 'loopd', false])
      expect([(svg.source.match(/M/g) || []).length, (svg.source.match(/<path fill="#ff7ac2"/g) || []).length, (svg.source.match(/<path fill="#5ea2ff"/g) || []).length]).toEqual([cells, 1, 1])
      expect(await header(desk)).toEqual(want)
      await desk.unmount()
    }
  }
  for (const surface of ['terminal', 'vscode', 'mobile'] as const) for (const metrics of [false, true]) {
    const ui = await $.ui.mount({ ...NARROW, surface })
    if (metrics) await ui.press({ key: 'view-metrics' })
    expect([surface, metrics, await svgsOf(ui), await glyphMark(ui)]).toEqual([surface, metrics, [], true])
    await ui.unmount()
  }
})

test('MARK: a desktop table without Svg draws the glyph rows, in both views and with no bodyColumns', ONLY, async ($, on) => {
  stubs(on, metricsWorld())
  on('ui.resolve', async (_: any, e: any, next: any) => {
    const { Svg, ...rest } = await next(e)
    return rest
  })
  mock.clock(on, { now: GENERATED })
  await open($)
  for (const mount of [NARROW, BARE]) for (const metrics of [false, true]) {
    const ui = await $.ui.mount({ ...mount, surface: 'desktop' })
    if (metrics) await ui.press({ key: 'view-metrics' })
    expect([metrics, await svgsOf(ui), await glyphMark(ui)]).toEqual([metrics, [], true])
    await ui.unmount()
  }
})

test('GROUND: a light /theme draws the light set; dark, auto, another custom, absent or refused draws the dark set', ONLY, async ($, on) => {
  const w = world(SNAP)
  w.files.set(COUNTS, versions('4.12.1', '4.12.3'))
  stubs(on, w)
  let answer: () => any = () => ({ value: {} })
  on('settings.read', () => answer())
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const head = async () => (await ui.findAll({ type: 'Text' })).find((el: any) => el.text === 'PROJECTS')?.props.color
  const hint = async () => ((await ui.drawn()) as any).children.at(-1).children[0].props.color
  const cases: [unknown, string][] = [
    [{ theme: 'light' }, '#9a3f22'], [{ theme: 'light-ansi' }, '#9a3f22'], [{ theme: 'light-daltonized' }, '#9a3f22'],
    [{ theme: 'custom:loopd:loopd-light' }, '#9a3f22'],
    [{ theme: 'dark' }, '#FCA17D'], [{ theme: 'auto' }, '#FCA17D'], [{ theme: 'custom:loopd:loopd' }, '#FCA17D'],
    [{ theme: 'custom:other:light' }, '#FCA17D'], [{ theme: 'lightish' }, '#FCA17D'], [{ theme: 42 }, '#FCA17D'],
    [{}, '#FCA17D'],
  ]
  for (const [settings, want] of cases) {
    answer = () => ({ value: settings })
    await ui.press({ key: 'refresh' })
    expect([settings, await head()]).toEqual([settings, want])
  }
  answer = () => ({ deny: 'no settings' })
  await ui.press({ key: 'refresh' })
  expect(await head()).toBe('#FCA17D')
  const texts = async () => await ui.findAll({ type: 'Text' })
  const tinted = async () => [...new Set((await texts()).map((el: any) => el.props.backgroundColor).filter(Boolean))].sort()
  const bands = async () => [...new Set((await ui.findAll({ type: 'Box' })).map((el: any) => el.props.backgroundColor).filter(Boolean))]
  expect([await tinted(), await bands()]).toEqual([[], []])
  answer = () => ({ value: { theme: 'light' } })
  await ui.press({ key: 'refresh' })
  const mark = (await ui.findAll({ type: 'Text' })).find((el: any) => el.text === '▄')?.props.color
  expect([await hint(), mark]).toEqual(['#b02a70', '#ff7ac2'])
  const tints = ['#dff3f1', '#e2f3e8', '#e5edfc', '#eef0f4', '#fce6f0']
  expect(await tinted()).toEqual(tints)
  expect((await texts()).filter((el: any) => tints.includes(el.props.color))).toEqual([])
  expect((await texts()).find((el: any) => el.text === 'NEEDS YOU')?.props.backgroundColor).toBeUndefined()
  expect(await bands()).toEqual([])
  const rules = (await texts()).filter((el: any) => /^─+$/.test(el.text)).map((el: any) => el.props.color)
  expect([rules.length > 0, [...new Set(rules)], (await texts()).some((el: any) => el.text.includes('░'))]).toEqual([true, ['#e2e6ed'], false])
  await ui.unmount()
})

test('GROUND: a light /theme puts the Metrics band on the muted tint under the theme text; dark keeps the slate', ONLY, async ($, on) => {
  stubs(on, metricsWorld())
  let answer: () => any = () => ({ value: { theme: 'light' } })
  on('settings.read', () => answer())
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...NARROW, surface: 'terminal' })
  await ui.press({ key: 'view-metrics' })
  const look = async () => [[...new Set((await ui.findAll({ type: 'Box' })).map((el: any) => el.props.backgroundColor).filter(Boolean))],
    (await ui.findAll({ type: 'Text' })).some((el: any) => el.props.color === '#f5f5f5')]
  expect(await look()).toEqual([['#eef0f4'], false])
  answer = () => ({ value: { theme: 'dark' } })
  await ui.press({ key: 'refresh' })
  expect(await look()).toEqual([['#2c2f37'], true])
  await ui.unmount()
})

// ---------------------------------------------------------------- the dispatch footer
const DISPATCH_STATE = CWD + '/.loopd/.tick-cost/dispatch-state'
const iso = (ms: number) => new Date(ms).toISOString().replace(/\.\d{3}Z$/, 'Z')
const hm = (ms: number) => { const d = new Date(ms); return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0') }
const LAST = GENERATED - 5 * 60000
const record = (w: World, line: string, mtimeMs = 7000) => w.files.set(DISPATCH_STATE, { text: line + '\n', mtimeMs })
const footerOf = async (ui: any) => (await shown(ui)).split('\n').filter(l => l.startsWith('Dispatch:'))

test('DISPATCH FOOTER: running within twice the gap, stopped past it or on a stop, never started with no record — above the buttons', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await footerOf(ui)).toEqual([NEVER])
  record(w, 'gap=30m last=' + iso(LAST) + ' stage=idle rc=0 lock=free')
  await ui.press({ key: 'refresh' })
  expect(await footerOf(ui)).toEqual(['Dispatch: every 30m · last pass ' + hm(LAST) + ' · next ~' + hm(LAST + 30 * 60000)])
  const drawn = ((await ui.drawn()) as any).children
  const at = drawn.findIndex((c: any) => c.type === 'Box' && c.props.key === 'buttons')
  expect(flat(drawn[at - 1])).toMatch(/^Dispatch: every 30m/)
  record(w, 'gap=30m last=' + iso(LAST) + ' stage=stopped rc=0 lock=free', 7001)
  await ui.press({ key: 'refresh' })
  expect(await footerOf(ui)).toEqual(['Dispatch: stopped — no pass since ' + hm(LAST) + ' (gap 30m) · /loopd:dispatch'])
  record(w, 'gap=30m last=' + iso(LAST) + ' stage=started rc=0 lock=free', 7002)
  await ui.press({ key: 'refresh' })
  expect(await footerOf(ui)).toEqual(['Dispatch: every 30m · started ' + hm(LAST) + ' · next ~' + hm(LAST + 30 * 60000)])
  w.files.delete(DISPATCH_STATE)
  await ui.press({ key: 'refresh' })
  expect(await footerOf(ui)).toEqual([NEVER])
  await ui.unmount()
})

test('DISPATCH FOOTER: the poll flips running to stopped as the clock passes twice the gap, with no file moving', ONLY, async ($, on) => {
  const w = world(SNAP)
  const last = GENERATED - 60 * 60000 + 2000
  record(w, 'gap=30m last=' + iso(last) + ' stage=spawn rc=0 lock=free')
  stubs(on, w)
  const clock = mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await footerOf(ui)).toEqual(['Dispatch: every 30m · last pass ' + hm(last) + ' · next ~' + hm(last + 30 * 60000)])
  const reads = w.reads
  await clock.advance(5000)
  expect(await footerOf(ui)).toEqual(['Dispatch: stopped — no pass since ' + hm(last) + ' (gap 30m) · /loopd:dispatch'])
  expect(w.reads).toBe(reads)
  await ui.unmount()
})

test('DISPATCH FOOTER: a held lock adds tick running since HH:MM, a stale or unattributable one tick blocked', ONLY, async ($, on) => {
  const w = world(SNAP)
  const since = LAST - 3 * 60000
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const running = 'Dispatch: every 30m · last pass ' + hm(LAST) + ' · next ~' + hm(LAST + 30 * 60000)
  const cases: [string, string][] = [
    ['held@' + iso(since), running + ' · tick running since ' + hm(since)],
    ['held', running + ' · tick running'],
    ['blocked', running + ' · tick blocked'],
    ['free', running],
  ]
  let m = 8000
  for (const [lock, want] of cases) {
    record(w, 'gap=30m last=' + iso(LAST) + ' stage=acquire rc=1 lock=' + lock, m++)
    await ui.press({ key: 'refresh' })
    expect(await footerOf(ui)).toEqual([want])
  }
  record(w, 'gap=30m last=' + iso(LAST - 61 * 60000) + ' stage=reap rc=4 lock=blocked', m++)
  await ui.press({ key: 'refresh' })
  expect(await footerOf(ui)).toEqual(['Dispatch: stopped — no pass since ' + hm(LAST - 61 * 60000) + ' (gap 30m) · /loopd:dispatch · tick blocked'])
  await ui.unmount()
})

test('DISPATCH FOOTER IN SIMPLE MODE: running, stopped and never started above Refresh, with no tick suffix', SIMPLE, async ($, on) => {
  const w = bundle()
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const foot = async () => (await everything(ui)).split('\n').filter(l => l.startsWith('Dispatch:'))
  expect(await foot()).toEqual([NEVER])
  record(w, 'gap=10m last=' + iso(LAST) + ' stage=spawn rc=0 lock=held@' + iso(LAST))
  await ui.press({ key: 'refresh' })
  expect(await foot()).toEqual(['Dispatch: every 10m · last pass ' + hm(LAST) + ' · next ~' + hm(LAST + 10 * 60000)])
  record(w, 'gap=10m last=' + iso(LAST - 30 * 60000) + ' stage=idle rc=0 lock=blocked', 7001)
  await ui.press({ key: 'refresh' })
  expect(await foot()).toEqual(['Dispatch: stopped — no pass since ' + hm(LAST - 30 * 60000) + ' (gap 10m) · /loopd:dispatch'])
  expect(await everything(ui)).not.toMatch(/tick/i)
  await ui.unmount()
})

test('DISPATCH FOOTER: a malformed record is one unreadable line, never a guessed state, and a junk lock adds nothing', ONLY, async ($, on) => {
  const w = world(SNAP)
  stubs(on, w)
  mock.clock(on, { now: GENERATED })
  await open($)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const unreadable = 'Dispatch: record unreadable · /loopd:dispatch'
  const bad = ['', 'garbage', 'gap=soon last=' + iso(LAST) + ' stage=idle rc=0 lock=free', 'gap=30m stage=idle rc=0 lock=free',
    'gap=30m last=yesterday stage=idle rc=0 lock=free', 'gap=30s last=' + iso(LAST) + ' stage=idle rc=0 lock=free', 'gap=99999m last=' + iso(LAST)]
  let m = 9000
  for (const line of bad) {
    record(w, line, m++)
    await ui.press({ key: 'refresh' })
    expect([line, await footerOf(ui)]).toEqual([line, [unreadable]])
  }
  const running = 'Dispatch: every 30m · last pass ' + hm(LAST) + ' · next ~' + hm(LAST + 30 * 60000)
  for (const [lock, want] of [['\u001b[31mheld', running], ['held@yesterday', running + ' · tick running'], ['', running], ['busy', running]] as const) {
    record(w, 'gap=30m last=' + iso(LAST) + ' stage=idle rc=0 lock=' + lock, m++)
    await ui.press({ key: 'refresh' })
    expect([lock, await footerOf(ui)]).toEqual([lock, [want]])
  }
  expect(await shown(ui)).not.toContain('\u001b')
  await ui.unmount()
})
