const $ = selector => document.querySelector(selector)
const clone = name => $(`#${name}-template`).content.firstElementChild.cloneNode(true)

function text(node, value) {
  if (node.textContent !== value) node.textContent = value
}

function element(tag, className, content) {
  const node = document.createElement(tag)
  if (className) node.className = className
  if (content !== undefined) node.textContent = content
  return node
}

function icon(svg, name) {
  svg.dataset.icon = name
  svg.querySelector('use').setAttribute('href', `/icons.svg#${name}`)
}

// MARK: Choices

const choices = ['mode', 'view', 'range', 'scale']
const chosen = name => $(`#${name} input:checked`).value

// Storage can be blocked; the page then starts from its defaults.
function restoreChoices() {
  try {
    const saved = JSON.parse(localStorage.getItem('tidemark')) ?? {}
    for (const name of choices) {
      const input = [...document.querySelectorAll(`#${name} input`)].find(input => input.value === saved[name])
      if (input) input.checked = true
    }
  } catch {}
}

function saveChoices() {
  try {
    localStorage.setItem('tidemark', JSON.stringify(Object.fromEntries(choices.map(name => [name, chosen(name)]))))
  } catch {}
}

// MARK: Text

const SECOND = 1000, MINUTE = 60 * SECOND, DAY = 86400 * SECOND

// The page is in English but keeps the viewer's 12- or 24-hour clock.
const { hourCycle } = new Intl.DateTimeFormat(undefined, { hour: 'numeric' }).resolvedOptions()
const twelveHour = hourCycle === 'h11' || hourCycle === 'h12'
const format = options => new Intl.DateTimeFormat('en-US', { hourCycle, ...options })
const moment = format({ month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })

// Bucket labels are the Mac's wall clock. Parse AND format them as UTC, never as viewer-local time.
const wall = options => format({ timeZone: 'UTC', ...options })
const wallDay = wall({ month: 'short', day: 'numeric' })
const wallDate = wall({ month: 'short', day: 'numeric', year: 'numeric' })
const wallWeekday = wall({ weekday: 'short', month: 'short', day: 'numeric' })
const wallHour = wall({ hour: 'numeric', minute: '2-digit' })
const wallTick = twelveHour ? wall({ hour: 'numeric' }) : wallHour
const wallMonth = wall({ month: 'short', year: 'numeric' })
const wallMonthOnly = wall({ month: 'short' })

const compact = new Intl.NumberFormat('en-US', { notation: 'compact', maximumFractionDigits: 1 })
const exact = new Intl.NumberFormat('en-US')
const dollars = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' })
const wholeDollars = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 })
const cost = usd => (usd >= 100 ? wholeDollars : dollars).format(usd)
const requests = count => `${exact.format(count)} ${count === 1 ? 'request' : 'requests'}`
const summary = totals => `${compact.format(totals.tokens)} tokens · ${cost(totals.cost)} · ${requests(totals.requests)}`

/** At most two units, like the companion: "<1m", "42m", "3h 12m", "2d 4h". */
function duration(ms) {
  const minutes = Math.floor(Math.max(0, ms) / MINUTE)
  if (minutes < 1) return '<1m'
  if (minutes < 60) return `${minutes}m`
  const hours = Math.floor(minutes / 60)
  if (hours < 24) return minutes % 60 ? `${hours}h ${minutes % 60}m` : `${hours}h`
  return hours % 24 ? `${Math.floor(hours / 24)}d ${hours % 24}h` : `${hours / 24}d`
}

const age = ms => ms < 0 ? 'clock mismatch' : ms < MINUTE ? 'just now' : `${duration(ms)} ago`

function percent(value) {
  if (value > 0 && value < 1) return '<1'
  return value > 99 && value < 100 ? '>99' : String(Math.round(value))
}

const share = (part, whole) => whole ? `${percent(part / whole * 100)}%` : '0%'

// MARK: Tooltip

// One tooltip for quota windows, chart marks and table rows. Names come from the Mac's
// database, so everything is inserted as text.
const tip = $('#tip')
let tipOwner

function showTip(owner, { title, lead, note, rows }, box, x = box.left + box.width / 2) {
  tipOwner = owner
  const head = element('p', 'tip-title', title)
  const value = element('p', 'tip-lead', lead)
  const parts = [head, value]
  if (note) parts.push(element('p', 'tip-note', note))
  const list = element('dl')
  for (const { kind, label, value, detail } of rows) {
    const row = element('div')
    if (kind) row.dataset.kind = kind
    row.append(element('dt', '', label), element('dd', '', value))
    if (detail) row.append(element('dd', 'detail', detail))
    list.append(row)
  }
  tip.replaceChildren(...parts, list)
  tip.classList.add('shown')
  const { offsetWidth: width, offsetHeight: height } = tip
  const { clientWidth, clientHeight } = document.documentElement
  let left = x - width / 2
  let top = box.top - height - 10
  if (top < 8) top = box.bottom + 10
  if (top + height > clientHeight - 8) {
    // A short screen, such as a phone on its side, has room only beside the mark.
    top = Math.max(8, Math.min(box.top, clientHeight - height - 8))
    left = x + 24 + width > clientWidth - 8 ? x - 24 - width : x + 24
  }
  left = Math.max(8, Math.min(left, clientWidth - width - 8))
  tip.style.transform = `translate(${Math.round(left)}px, ${Math.round(top)}px)`
}

function hideTip() {
  tipOwner = undefined
  tip.classList.remove('shown')
}

// Elements outside the chart that explain themselves on hover, focus or tap.
const details = new WeakMap()
const detailed = event => event.target.closest?.('.window, .group')

function showDetails(node, x) {
  const content = details.get(node)?.()
  if (content) showTip(node, content, node.getBoundingClientRect(), x)
}

document.addEventListener('pointermove', event => {
  if (event.pointerType === 'touch') return
  const node = detailed(event)
  if (node) showDetails(node, node.matches('.group') ? event.clientX : undefined)
  else if (tipOwner && tipOwner !== chart) hideTip()
})
document.addEventListener('focusin', event => {
  const node = detailed(event)
  if (node) showDetails(node)
})
document.addEventListener('focusout', event => { if (detailed(event) === tipOwner) hideTip() })
document.documentElement.addEventListener('pointerleave', () => { if (tipOwner !== chart) hideTip() })
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape') return
  select(null)
  hideTip()
})
window.addEventListener('scroll', () => { select(null); hideTip() }, { passive: true })

/** Replaces rows, then returns keyboard focus to the same item, which an upload may have moved. */
function replaceRows(container, rows) {
  const key = container.contains(document.activeElement) ? document.activeElement.dataset.key : undefined
  container.replaceChildren(...rows)
  if (key !== undefined) {
    [...container.querySelectorAll('[data-key]')].find(node => node.dataset.key === key)?.focus({ preventScroll: true })
  }
  if (tipOwner && !tipOwner.isConnected) hideTip()
}

// MARK: Plans

const services = { claude: 'Claude Code', codex: 'Codex', gemini: 'Gemini' }
const tiers = {
  free: 'Free', go: 'Go', plus: 'Plus', pro: 'Pro', prolite: 'Pro Lite',
  max: 'Max', team: 'Team', business: 'Business', enterprise: 'Enterprise', edu: 'Edu'
}
const kinds = {
  five_hour: '5-hour', seven_day: 'Weekly', '30_day': '30-day',
  seven_day_opus: 'Weekly · Opus', seven_day_sonnet: 'Weekly · Sonnet', seven_day_fable: 'Weekly · Fable',
  five_hour_gemini: '5-hour · Gemini', seven_day_gemini: 'Weekly · Gemini',
  five_hour_3p: '5-hour · 3P', seven_day_3p: 'Weekly · 3P', primary: 'Primary', secondary: 'Secondary'
}

function windowName(kind) {
  return kinds[kind] ?? `${duration(Number(kind.slice('window_'.length)) * SECOND)} window`
}

/** What a window shows now. An old reading, or one from before a reset, has no percentage. */
function reading({ observedAt, usedPercent, resetsAt, durationSeconds, forecast }, now, remaining) {
  const sinceReading = now - Date.parse(observedAt)
  const untilReset = resetsAt === undefined ? undefined : Date.parse(resetsAt) - now
  const unknown = sinceReading < 0 || usedPercent === undefined ? 'Unknown'
    : untilReset <= 0 ? 'Reset passed'
    : sinceReading >= 30 * MINUTE ? 'Stale' : ''
  const elapsed = durationSeconds && untilReset > 0
    ? Math.max(0, 100 - untilReset / (durationSeconds * SECOND) * 100) : undefined
  const orient = value => value === undefined ? undefined : remaining ? 100 - value : value
  return {
    unknown, sinceReading, untilReset,
    value: unknown ? undefined : orient(usedPercent),
    pace: unknown ? undefined : orient(elapsed),
    forecast: !unknown && forecast && Date.parse(forecast.runsOutAt) > now ? forecast : undefined
  }
}

let updaters = []

function quotaWindow(data) {
  const view = clone('window')
  const name = windowName(data.kind)
  const [amount, fill, pace, reset, warning] = ['.percent', '.fill', '.pace', '.reset', '.forecast']
    .map(selector => view.querySelector(selector))
  text(view.querySelector('h4'), name)

  updaters.push((now, remaining) => {
    const state = reading(data, now, remaining)
    const known = state.value !== undefined
    const word = remaining ? 'left' : 'used'
    text(amount, known ? `${percent(state.value)}%` : '—')
    view.classList.toggle('unknown', !known)
    fill.style.width = `${state.value ?? 0}%`
    pace.hidden = state.pace === undefined
    pace.style.left = `${state.pace ?? 0}%`
    const status = state.unknown ? `${state.unknown} · ${age(state.sinceReading)}`
      : state.untilReset === undefined ? 'Reset unknown' : `Resets in ${duration(state.untilReset)}`
    text(reset, status)
    view.dataset.pace = state.forecast?.pace ?? ''
    warning.hidden = !state.forecast
    const out = state.forecast ? `Out in ~${duration(Date.parse(state.forecast.runsOutAt) - now)}` : ''
    if (state.forecast) icon(warning.querySelector('svg'), state.forecast.pace === 'rapid' ? 'chevrons-up' : 'arrow-up-right')
    text(warning.querySelector('span'), out)
    const label = [name, known ? `${percent(state.value)}% ${word}` : '', status, out].filter(Boolean).join(', ')
    if (view.getAttribute('aria-label') !== label) view.setAttribute('aria-label', label)
  })

  details.set(view, () => {
    const now = Date.now()
    const remaining = chosen('mode') === 'remaining'
    const state = reading(data, now, remaining)
    const word = remaining ? 'left' : 'used'
    const rows = []
    if (state.pace !== undefined) rows.push({ label: 'Even pace', value: `${percent(state.pace)}% ${word}` })
    if (state.forecast) rows.push({ label: 'Runs out', value: `~${moment.format(Date.parse(state.forecast.runsOutAt))}` })
    if (data.resetsAt) rows.push({ label: state.untilReset > 0 ? 'Resets' : 'Reset', value: moment.format(Date.parse(data.resetsAt)) })
    rows.push({ label: 'Updated', value: age(state.sinceReading) })
    const last = data.usedPercent === undefined ? undefined : remaining ? 100 - data.usedPercent : data.usedPercent
    return {
      title: name,
      lead: state.unknown || `${percent(state.value)}% ${word}`,
      note: state.unknown && last !== undefined ? `Last seen ${percent(last)}% ${word}`
        : state.forecast && `${state.forecast.pace === 'rapid' ? 'Rapid' : 'Fast'} pace`,
      rows
    }
  })
  return view
}

function renderPlans(plans) {
  updaters = []
  const windows = plans.flatMap(plan => plan.windows)
  $('#accounts').hidden = !plans.length
  $('#no-plans').hidden = !!plans.length
  $('#mode').hidden = !windows.length
  $('#pace-key').hidden = !windows.some(window => window.durationSeconds)
  const numbered = new Set(plans.filter(plan => plan.number > 1).map(plan => plan.service))
  const columns = Math.min(4, Math.max(2, ...plans.map(plan => plan.windows.length)))
  $('#accounts').dataset.columns = columns
  const rows = plans.map(({ service, number, tier, windows }) => {
    const row = clone('plan')
    icon(row.querySelector('.icon'), service)
    text(row.querySelector('h3'), services[service] + (numbered.has(service) ? ` #${number}` : ''))
    const note = row.querySelector('.who p')
    // The Mac reads all of an account's windows at once.
    updaters.push(now => text(note, [
      tiers[tier], windows.length ? `updated ${age(now - Date.parse(windows[0].observedAt))}` : 'No reading yet'
    ].filter(Boolean).join(' · ')))
    for (const window of windows) {
      const view = quotaWindow(window)
      view.dataset.key = `${service} ${number} ${window.kind}`
      row.querySelector('.windows').append(view)
    }
    return row
  })
  replaceRows($('#accounts'), rows)
}

function updatePlans(now) {
  const remaining = chosen('mode') === 'remaining'
  for (const update of updaters) update(now, remaining)
}

// MARK: Usage

const fields = [
  ['cacheRead', 'Cache read'], ['input', 'Input'], ['cacheWrite', 'Cache write'], ['output', 'Output']
]
const rangeNames = {
  today: 'Today', '24h': 'Last 24 hours', '7d': 'Last 7 days', '14d': 'Last 14 days', '30d': 'Last 30 days', all: 'All time'
}
const appNames = {
  claude: 'Claude Code', codex: 'Codex', gemini: 'Gemini CLI', opencode: 'OpenCode', grokbuild: 'Grok Build',
  omp: 'Oh My Pi', pi: 'Pi', agy: 'Antigravity CLI'
}
const appIcons = {
  claude: 'claude', codex: 'codex', gemini: 'gemini', opencode: 'opencode', grokbuild: 'grok', pi: 'pi',
  agy: 'antigravity', copilot: 'githubcopilot'
}
const vendors = [
  [/claude/i, 'claude'], [/gpt|codex|openai|^o\d/i, 'openai'], [/gemini|gemma/i, 'gemini'], [/grok/i, 'grok'],
  [/deepseek/i, 'deepseek'], [/qwen/i, 'qwen'], [/glm/i, 'zhipu'], [/kimi|moonshot/i, 'kimi'], [/minimax/i, 'minimax'],
  [/mistral|mixtral|codestral/i, 'mistral'], [/llama/i, 'meta'], [/^(mai|phi)-/i, 'microsoft']
]

function totals([label, requests, cost, input, output, cacheWrite, cacheRead]) {
  return { label, requests, cost, input, output, cacheWrite, cacheRead, tokens: input + output + cacheWrite + cacheRead }
}

function add(rows) {
  const sum = totals(['', 0, 0, 0, 0, 0, 0])
  for (const row of rows) for (const key in sum) if (key !== 'label') sum[key] += row[key]
  return sum
}

const withTime = row => ({ ...row, time: Date.parse(row.label.length === 10 ? row.label : `${row.label}Z`) })

const breakdown = row => fields.map(([kind, label]) => (
  { kind, label, value: compact.format(row[kind]), detail: share(row[kind], row.tokens) }
))

const explain = (title, row) => ({
  title, lead: `${compact.format(row.tokens)} tokens`, note: `${cost(row.cost)} · ${requests(row.requests)}`,
  rows: breakdown(row)
})

let history        // The last upload's history, or undefined.
let ranges = {}
let page = 0       // The heat map span; 0 ends with the current week.
let expanded = false

function renderHistory(upload) {
  history = upload
  $('#history').hidden = !upload
  $('#no-history').hidden = !!upload
  for (const name of ['view', 'range']) $(`#${name}`).hidden = !upload
  ranges = {}
  for (const [name, range] of Object.entries(upload?.ranges ?? {})) {
    const timed = rows => rows?.map(row => withTime(totals(row)))
    ranges[name] = {
      buckets: timed(range.buckets), days: timed(range.days),
      apps: range.apps.map(totals), models: range.models.map(totals)
    }
  }
  if (upload) renderUsage()
}

function renderUsage({ animate = false } = {}) {
  const name = chosen('range')
  const view = chosen('view')
  const range = ranges[name]
  const total = add(range.apps)

  const days = range.days ?? range.buckets
  const [first, last] = [days[0].time, days.at(-1).time]
  const dates = name === 'today' ? wallWeekday.format(first) : name === '24h' ? ''
    : name === 'all' ? `since ${wallDate.format(first)}` : wallDay.formatRange(first, last)
  text($('#span'), [rangeNames[name], dates].filter(Boolean).join(' · '))
  text($('#total'), compact.format(total.tokens))
  $('#total').title = exact.format(total.tokens)
  text($('#cost'), cost(total.cost))
  text($('#requests'), requests(total.requests))
  $('#mix').classList.toggle('none', !total.tokens)
  for (const segment of $('#mix').children) {
    segment.hidden = !total[segment.dataset.kind]
    segment.style.flexGrow = total.tokens ? total[segment.dataset.kind] / total.tokens : 0
  }
  $('#kinds').replaceChildren(...breakdown(total).map(({ kind, label, value, detail }) => {
    const item = element('div')
    item.dataset.kind = kind
    item.append(element('dt', '', label), element('dd', '', value), element('dd', 'detail', detail))
    return item
  }))

  const empty = !total.tokens && !total.requests
  const timed = view === 'time' && !empty
  $('#empty').hidden = !empty
  text($('#empty'), empty ? `No usage ${name === 'today' ? 'today' : name === 'all' ? 'yet' : `in the ${rangeNames[name].toLowerCase()}`}` : '')
  $('#caption').hidden = $('#chart').hidden = !timed
  $('#scale').hidden = name !== 'all'
  $('#groups').hidden = empty || view === 'time'
  if (timed) renderChart(animate)
  else select(null)
  if (!$('#groups').hidden) renderGroups(range[view], view, total)
}

// MARK: Breakdown by app and model

function renderGroups(rows, view, total) {
  const limit = 6
  const folds = rows.length > limit
  const named = folds && !expanded ? rows.slice(0, limit - 1) : rows
  const noun = view === 'apps' ? 'apps' : 'models'

  function group(row, name, symbol) {
    const item = clone('group')
    item.dataset.key = `${view} ${row.label}`
    icon(item.querySelector('.icon'), symbol)
    const label = item.querySelector('.name')
    text(label, name)
    label.title = name
    item.querySelector('.share i').style.width = `${total.tokens ? row.tokens / total.tokens * 100 : 0}%`
    text(item.querySelector('.percent'), share(row.tokens, total.tokens))
    text(item.querySelector('.tokens'), compact.format(row.tokens))
    text(item.querySelector('.money'), cost(row.cost))
    text(item.querySelector('.count'), exact.format(row.requests))
    item.setAttribute('aria-label', `${name}: ${share(row.tokens, total.tokens)}, ${summary(row)}`)
    details.set(item, () => explain(name, row))
    return item
  }

  function toggle(label) {
    const button = element('button', 'fold', label)
    button.dataset.key = 'fold'
    button.setAttribute('aria-expanded', String(expanded))
    button.addEventListener('click', () => {
      expanded = !expanded
      renderUsage()
      $('#groups .fold').focus({ preventScroll: true })
    })
    return button
  }

  const head = element('li', 'columns')
  head.setAttribute('aria-hidden', 'true')
  for (const label of [view === 'apps' ? 'App' : 'Model', 'Share', 'Tokens', 'Cost', 'Requests']) head.append(element('span', '', label))
  const items = [head, ...named.map(row => view === 'apps'
    ? group(row, appNames[row.label] ?? (row.label.charAt(0).toUpperCase() + row.label.slice(1)), appIcons[row.label] ?? 'terminal')
    : group(row, /^(unknown)?$/i.test(row.label) ? 'Unknown model' : row.label,
      vendors.find(([pattern]) => pattern.test(row.label))?.[1] ?? 'cpu'))]
  if (folds && !expanded) {
    const rest = rows.slice(named.length)
    const label = `${rest.length} other ${noun}`
    const item = group(add(rest), label, view === 'apps' ? 'layers' : 'cpu')
    item.querySelector('.name').replaceChildren(toggle(label))
    item.removeAttribute('tabindex')
    items.push(item)
  } else if (folds) {
    const item = element('li', 'less')
    item.append(toggle(`Show fewer ${noun}`))
    items.push(item)
  }
  replaceRows($('#groups'), items)
}

// MARK: Charts

// Bars and the heat map share one selection, driven by the pointer, touch or arrow keys.
// `plot` has the marks, the index under a point, and how far each arrow key moves.
const chart = $('#chart')
let plot
let selected = null

function select(index, { announce = false } = {}) {
  if (!plot || !plot.marks[index]) index = null
  if (selected !== null) plot?.marks[selected]?.node.classList.remove('on')
  selected = index
  chart.classList.toggle('selecting', index !== null)
  if (index === null) {
    if (tipOwner === chart) hideTip()
    text($('#live'), '')
    return
  }
  const { node, title, row } = plot.marks[index]
  node.classList.add('on')
  // Above the whole plot, so the details never cover the marks around this one.
  const { top, bottom } = chart.getBoundingClientRect()
  const { left, width } = node.getBoundingClientRect()
  showTip(chart, explain(title, row), { top, bottom, left, width })
  if (announce) text($('#live'), `${title}: ${summary(row)}`)
}

function point(event) {
  const index = plot?.at(event.clientX, event.clientY) ?? null
  if (index !== selected || index === null) select(index)
}
chart.addEventListener('pointermove', point)
chart.addEventListener('pointerdown', point)
// A finger leaves the details up; tapping elsewhere moves focus away and closes them.
chart.addEventListener('pointerleave', event => { if (event.pointerType !== 'touch') select(null) })
document.addEventListener('pointerdown', event => { if (!chart.contains(event.target)) select(null) })
chart.addEventListener('blur', () => select(null))
chart.addEventListener('focus', () => {
  if (chart.matches(':focus-visible') && selected === null) select(plot?.newest, { announce: true })
})
chart.addEventListener('keydown', event => {
  if (!plot) return
  const last = plot.marks.length - 1
  const moves = { ArrowLeft: -plot.column, ArrowRight: plot.column, ArrowUp: -1, ArrowDown: 1 }
  let index
  if (event.key in moves) index = (selected ?? plot.newest) + moves[event.key]
  else if (event.key === 'Home') index = 0
  else if (event.key === 'End') index = last
  else return
  event.preventDefault()
  select(Math.min(last, Math.max(0, index)), { announce: true })
})

let drawnWidth = 0

function renderChart(animate) {
  const name = chosen('range')
  const heat = name === 'all' && chosen('scale') === 'days'
  const range = ranges[name]
  const rows = heat ? range.days : range.buckets
  const unit = name === 'today' || name === '24h' ? 'hour' : name === 'all' && !heat ? 'month' : 'day'
  const titles = {
    hour: time => name === 'today' ? wallHour.format(time) : `${wallWeekday.format(time)}, ${wallHour.format(time)}`,
    day: time => (heat ? wallDate : wallWeekday).format(time), month: time => wallMonth.format(time)
  }
  const busiest = rows.reduce((best, row) => row.tokens > best.tokens ? row : best)
  text($('#readout'), busiest.tokens ? `Busiest ${titles[unit](busiest.time)} · ${summary(busiest)}` : '')
  $('#pager').hidden = !heat

  const reading = plot?.key === `${name} ${heat}` ? plot.marks[selected]?.row.time : undefined
  select(null)
  chart.className = heat ? 'heat' : 'bars'
  drawnWidth = chart.clientWidth
  plot = (heat ? heatmap : barChart)(rows, { unit, title: titles[unit], peak: busiest.tokens })
  plot.key = `${name} ${heat}`
  chart.setAttribute('aria-label', `Tokens by ${unit}, ${rangeNames[name].toLowerCase()}. ${$('#readout').textContent}. Use the arrow keys to read each ${unit}.`)
  chart.classList.toggle('enter', animate)
  // A live upload must not take away the mark being read. Find it by time: as hours pass, every
  // index moves, and the oldest mark leaves the range.
  if (reading !== undefined) select(plot.marks.findIndex(mark => mark.row.time === reading))
}

/** Clean axis steps: 1, 2, 2.5 or 5 times a power of ten. */
function axisStep(peak) {
  const rough = peak / 5
  const unit = 10 ** Math.floor(Math.log10(rough))
  return [1, 2, 2.5, 5, 10].find(step => step * unit >= rough) * unit
}

function barChart(rows, { unit, title, peak }) {
  const step = Math.max(1, peak ? axisStep(peak) : 1)
  const lines = Math.max(1, Math.ceil(peak / step))
  const grid = element('div', 'grid')
  for (let line = lines; line >= 0; line--) grid.append(element('span', '', peak || !line ? compact.format(line * step) : ''))
  const bars = element('div', 'columns')
  const tick = { hour: wallTick, day: wallDay, month: wallMonth }[unit]
  const marks = rows.map(row => {
    const node = element('div', 'bar')
    const fill = element('i')
    fill.style.height = row.tokens ? `max(2px, ${row.tokens / (lines * step) * 100}%)` : '0'
    node.append(fill)
    bars.append(node)
    return { node, row, title: title(row.time) }
  })
  chart.replaceChildren(grid, bars)

  // Label as many bars as fit: whole divisions of a day for hours, back from the newest otherwise.
  const space = { hour: 50, day: 54, month: 70 }[unit] / (bars.clientWidth / rows.length)
  const every = unit === 'hour' ? [1, 2, 3, 4, 6, 12].find(step => step >= space) ?? 12 : Math.ceil(space)
  rows.forEach((row, index) => {
    if ((unit === 'hour' ? index : rows.length - 1 - index) % every === 0) {
      marks[index].node.append(element('span', 'tick', tick.format(row.time)))
    }
  })
  return {
    marks, column: 1, newest: rows.findLastIndex(row => row.tokens),
    at(x) {
      const box = bars.getBoundingClientRect()
      return Math.min(rows.length - 1, Math.max(0, Math.floor((x - box.left) / box.width * rows.length)))
    }
  }
}

const weekday = time => (new Date(time).getUTCDay() + 6) % 7  // Monday is 0.

/** Monday-first weeks; one scale for every span, so the same shade is always the same usage. */
function heatmap(days, { title, peak }) {
  const [first, last] = [days[0].time, days.at(-1).time]
  const end = last + (7 - weekday(last)) * DAY
  // A short history gets larger cells instead of a year of blank weeks.
  const [fewest, most] = chart.clientWidth < 620 ? [18, 27] : [36, 53]
  const weeks = Math.min(most, Math.max(fewest, Math.ceil((end - first) / DAY / 7)))
  const span = weeks * 7
  const lastPage = Math.floor(((end - first) / DAY - 1) / span)
  page = Math.min(Math.max(0, page), lastPage)
  const stop = end - page * span * DAY
  const start = stop - span * DAY
  const visible = days.filter(day => day.time >= start && day.time < stop)
  text($('#weeks'), wallMonth.formatRange(visible[0].time, visible.at(-1).time))
  $('#pager').hidden = lastPage === 0
  $('#older').disabled = page === lastPage
  $('#newer').disabled = page === 0

  const months = element('div', 'months')
  const cells = element('div', 'cells')
  const names = element('div', 'weekdays')
  months.style.setProperty('--weeks', weeks)
  cells.style.setProperty('--weeks', weeks)
  for (const name of ['Mon', '', 'Wed', '', 'Fri', '', '']) names.append(element('span', '', name))
  const offset = (visible[0].time - start) / DAY
  const firstWeek = Math.floor(offset / 7)
  const starts = []
  for (let week = firstWeek; week < weeks - 1; week++) {
    const monday = start + week * 7 * DAY
    if (week === firstWeek || new Date(monday).getUTCDate() <= 7) starts.push([week, monday])
  }
  // The first month is often only a few days long, with no room for its name.
  if (starts.length > 1 && starts[1][0] - starts[0][0] < 3) starts.shift()
  for (const [week, monday] of starts) {
    const label = element('span', '', wallMonthOnly.format(monday))
    label.style.gridColumn = `${week + 1} / span ${Math.min(3, weeks - week)}`
    months.append(label)
  }
  const marks = visible.map((row, index) => {
    const node = element('div', 'cell')
    node.dataset.level = row.tokens ? Math.min(4, Math.max(1, Math.ceil(Math.sqrt(row.tokens / peak) * 4))) : 0
    node.style.gridArea = `${(offset + index) % 7 + 1} / ${Math.floor((offset + index) / 7) + 1}`
    cells.append(node)
    return { node, row, title: title(row.time) }
  })
  // A short history may not reach every weekday. Empty rows would collapse and shift the others
  // away from where `at` looks for them.
  for (let day = 1; day <= 7; day++) {
    const spacer = element('div', 'cell spacer')
    spacer.style.gridArea = `${day} / 1`
    cells.append(spacer)
  }
  const legend = element('div', 'legend')
  legend.setAttribute('aria-hidden', 'true')
  legend.append('Less')
  for (let level = 0; level <= 4; level++) {
    const cell = element('div', 'cell')
    cell.dataset.level = level
    legend.append(cell)
  }
  legend.append('More')
  chart.replaceChildren(months, names, cells, legend)
  return {
    marks, column: 7, newest: marks.length - 1,
    // Gaps belong to the cell before them, so the details never flicker.
    at(x, y) {
      const box = cells.getBoundingClientRect()
      const week = Math.floor((x - box.left) / box.width * weeks)
      const day = Math.floor((y - box.top) / box.height * 7)
      const index = week * 7 + day - offset
      return week >= 0 && week < weeks && day >= 0 && day < 7 && marks[index] ? index : null
    }
  }
}

function turn(pages) {
  page += pages
  renderUsage()
}
$('#older').addEventListener('click', () => turn(1))
$('#newer').addEventListener('click', () => turn(-1))

// Axis labels and the number of weeks depend on the width.
new ResizeObserver(() => {
  if (history && !chart.hidden && chart.clientWidth !== drawnWidth) renderUsage()
}).observe($('#history'))

// MARK: Connection

const stamp = $('#stamp')
const synced = $('#synced')
const retry = $('#retry')
let feed
let received
let capturedAt
let lateAfter
let waiting = false

function updateStatus(now) {
  const closed = feed.readyState === EventSource.CLOSED
  const disconnected = !navigator.onLine || feed.readyState !== EventSource.OPEN
  const since = Math.max(0, now - received)
  const late = since >= lateAfter
  const status = !navigator.onLine ? 'Offline' : closed ? 'Disconnected'
    : disconnected ? (received !== undefined || waiting ? 'Reconnecting…' : 'Connecting…')
    : waiting ? 'No upload yet' : late ? 'Late' : ''
  text($('#connection'), status)
  text(synced, received === undefined ? '' : `${late ? 'Last upload' : 'Synced'} ${age(since)}`)
  retry.hidden = !closed || !navigator.onLine
  stamp.dataset.state = disconnected || late ? 'trouble' : received === undefined ? '' : 'current'
  if (received === undefined) {
    text($('#welcome-title'), waiting ? 'No usage data' : disconnected ? status : 'Waiting for usage data…')
    text($('#welcome-detail'), waiting ? 'The first upload from the Mac will appear here.' : '')
  }
}

/** The Mac's clock differs from this device's when its current hour has another name here. */
function inAnotherTimeZone() {
  const here = new Date(capturedAt)
  const hour = new Date(ranges['24h'].buckets.at(-1).time)
  return here.getHours() !== hour.getUTCHours() || here.getDate() !== hour.getUTCDate()
}

function updateNotes(now) {
  if (!history) return text($('#notes'), '')
  text($('#notes'), [
    'Costs are API-equivalent estimates, not a bill.',
    history.latestRecordAt && `Last request ${age(now - Date.parse(history.latestRecordAt))}.`,
    inAnotherTimeZone() && 'Hours and dates are the Mac’s.'
  ].filter(Boolean).join(' '))
}

function tick() {
  const now = Date.now()
  updateStatus(now)
  if (received === undefined) return
  updatePlans(now)
  updateNotes(now)
}

function onMessage(event) {
  const record = JSON.parse(event.data)
  waiting = record === null
  $('#welcome').hidden = !waiting
  $('#plans').hidden = waiting
  $('#usage').hidden = waiting
  if (record) {
    received = Date.parse(record.receivedAt)
    synced.dateTime = record.receivedAt
    synced.title = new Date(received).toLocaleString()
    capturedAt = Date.parse(record.snapshot.capturedAt)
    lateAfter = 3 * record.snapshot.intervalSeconds * SECOND
    renderPlans(record.snapshot.plans)
    renderHistory(record.snapshot.history)
  } else {
    received = undefined
  }
  // The upload may have hidden what the open details describe.
  if (tipOwner && !tipOwner.checkVisibility()) {
    select(null)
    hideTip()
  }
  tick()
}

function connect() {
  feed = new EventSource('/v1/events')
  feed.onmessage = onMessage
  feed.onerror = feed.onopen = () => updateStatus(Date.now())
  updateStatus(Date.now())
}

restoreChoices()
$('#mode').addEventListener('change', () => { saveChoices(); updatePlans(Date.now()) })
for (const name of ['view', 'range', 'scale']) {
  $(`#${name}`).addEventListener('change', () => {
    saveChoices()
    if (name !== 'scale') expanded = false
    page = 0
    renderUsage({ animate: true })
  })
}
// EventSource retries transient failures itself. A terminal HTTP error needs a new stream.
retry.addEventListener('click', connect)
window.addEventListener('offline', tick)
window.addEventListener('online', () => feed.readyState === EventSource.CLOSED ? connect() : tick())
document.addEventListener('visibilitychange', () => { if (!document.hidden) tick() })
connect()
setInterval(tick, 5 * SECOND)
