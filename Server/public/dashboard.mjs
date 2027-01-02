const $ = selector => document.querySelector(selector)
const clone = name => $(`#${name}-template`).content.firstElementChild.cloneNode(true)

function text(node, value) {
  if (node.textContent !== value) node.textContent = value
}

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
  if (kinds[kind]) return kinds[kind]
  const seconds = Number(kind.slice('window_'.length))
  if (seconds % 86400 === 0) return `${seconds / 86400}-day`
  if (seconds % 3600 === 0) return `${seconds / 3600}-hour`
  if (seconds % 60 === 0) return `${seconds / 60}-min`
  return `${seconds}s`
}

function elapsed(ms) {
  const seconds = Math.floor(ms / 1000)
  if (seconds < 60) return `${seconds}s`
  if (seconds < 3600) return `${Math.floor(seconds / 60)}m`
  if (seconds < 86400) return `${Math.floor(seconds / 3600)}h`
  return `${Math.floor(seconds / 86400)}d`
}

function countdown(ms) {
  const seconds = Math.ceil(ms / 1000)
  const minutes = Math.floor(seconds / 60)
  const hours = Math.floor(minutes / 60)
  if (hours >= 24) return `${Math.floor(hours / 24)}d ${hours % 24}h`
  if (hours) return `${hours}h ${String(minutes % 60).padStart(2, '0')}m`
  if (minutes) return `${minutes}m ${seconds % 60}s`
  return `${seconds}s`
}

function timestamp(node, iso) {
  node.dateTime = iso
  node.title = new Date(iso).toLocaleString()
  return Date.parse(iso)
}

// Only clocks and values whose validity depends on time participate in the one-second tick.
const clocks = []
function showAge(node, iso) {
  const observed = timestamp(node, iso)
  clocks.push(now => text(node, now < observed ? 'Future reading' : `${elapsed(now - observed)} ago`))
}

function quotaWindow({ kind, observedAt, usedPercent, resetsAt }, sharedAge) {
  const view = clone('window')
  const name = windowName(kind)
  text(view.querySelector('h4'), name)
  if (!sharedAge) showAge(view.querySelector('.age'), observedAt)
  const orb = view.querySelector('.orb')
  const value = view.querySelector('.pct span')
  const water = view.querySelector('.water')
  const problem = view.querySelector('.problem')
  const label = view.querySelector('.reset-label')
  const reset = view.querySelector('.reset')
  const observed = Date.parse(observedAt)
  const deadline = resetsAt && timestamp(reset, resetsAt)
  let previousReason, previousMode

  clocks.push((now, remaining) => {
    const expired = deadline !== undefined && deadline <= now
    const reason = now < observed || usedPercent === undefined ? 'Unknown'
      : expired ? 'Reset passed' : now - observed >= 1800000 ? 'Stale' : ''
    if (previousReason !== reason || previousMode !== remaining) {
      previousReason = reason
      previousMode = remaining
      const percent = reason ? null : remaining ? 100 - usedPercent : usedPercent
      text(problem, reason)
      orb.classList.toggle('unknown', !!reason)
      const amount = percent === null ? '—' : percent > 0 && percent < 1 ? '<1'
        : percent > 99 && percent < 100 ? '>99' : String(Math.round(percent))
      text(value, amount)
      orb.setAttribute('aria-label', `${name}: ${reason || `${amount}% ${remaining ? 'remaining' : 'used'}`}`)
      if (percent !== null) {
        water.hidden = percent === 0
        orb.style.setProperty('--level', `${percent}%`)
      } else {
        orb.style.removeProperty('--level')
      }
    }
    text(label, expired ? '' : deadline === undefined ? 'Reset unknown' : 'Resets in')
    text(reset, deadline > now ? countdown(deadline - now) : '')
  })
  return view
}

function renderPlans(plans) {
  clocks.length = 0
  const hasWindows = plans.some(plan => plan.windows.length)
  $('#mode').hidden = !hasWindows
  $('#no-plans').hidden = plans.length !== 0
  const duplicate = new Set()
  for (const plan of plans) if (plan.number > 1) duplicate.add(plan.service)
  const cards = plans.map(({ service, number, tier, windows }) => {
    const card = clone('plan')
    card.classList.add(service)
    text(card.querySelector('.name'), services[service] + (duplicate.has(service) ? ` #${number}` : ''))
    if (tier) text(card.querySelector('.tier'), tiers[tier])
    const list = card.querySelector('.windows')
    list.hidden = !windows.length
    card.querySelector('.no-windows').hidden = !!windows.length
    if (windows.length) {
      const first = windows[0].observedAt
      const sharedAge = windows.every(window => window.observedAt === first)
      if (sharedAge) showAge(card.querySelector('.age'), first)
      for (const window of windows) list.append(quotaWindow(window, sharedAge))
    }
    return card
  })
  $('.accounts').replaceChildren(...cards)
}

function updatePlans(now) {
  const remaining = $('#mode input:checked').value === 'remaining'
  for (const tick of clocks) tick(now, remaining)
}
$('#mode').addEventListener('change', () => updatePlans(Date.now()))

const fields = ['cacheRead', 'input', 'cacheWrite', 'output']
const compact = new Intl.NumberFormat('en-US', { notation: 'compact', minimumFractionDigits: 1, maximumFractionDigits: 1 })
const exact = new Intl.NumberFormat('en-US', { maximumFractionDigits: 2 })
const axis = new Intl.NumberFormat('en-US', { notation: 'compact', maximumFractionDigits: 1 })

function count(node, number) {
  const formatted = exact.format(number)
  const abbreviated = number >= 1000
  node.value = String(number)
  if (!node.firstElementChild) {
    const short = document.createElement('span')
    short.setAttribute('aria-hidden', 'true')
    const full = document.createElement('span')
    full.className = 'exact'
    node.append(short, full)
  }
  text(node.firstElementChild, abbreviated ? compact.format(number) : formatted)
  text(node.lastElementChild, formatted)
  if (abbreviated) node.tabIndex = 0
  else node.removeAttribute('tabindex')
}

// These keys are calendar dates on the Mac. Parse AND format at UTC, never viewer-local midnight.
const calendar = { timeZone: 'UTC', month: 'short', day: 'numeric' }
const shortDate = new Intl.DateTimeFormat('en-US', calendar)
const fullDate = new Intl.DateTimeFormat('en-US', { ...calendar, year: 'numeric' })
const bars = $('.bars')
const previous = $('#previous')
const next = $('#next')
let history = []
let days = []
let pinned = null  // No pin follows the newest day as the window rolls over.
let selected = 0

function inspect(index) {
  const day = days[index]
  if (!day) return
  selected = index
  pinned = index === days.length - 1 ? null : day.date
  bars.children[index].querySelector('input').checked = true
  previous.setAttribute('aria-disabled', index === 0)
  next.setAttribute('aria-disabled', index === days.length - 1)
  const when = $('.when time')
  when.dateTime = day.date
  when.title = fullDate.format(day.time)
  text(when, day.currentYear ? shortDate.format(day.time) : when.title)
  count($('#day-total'), day.total)
  const mix = $('.mix')
  mix.classList.toggle('empty', day.total === 0n)
  fields.forEach((field, i) => {
    count($(`#${field}`), day[field])
    const segment = mix.children[i]
    segment.hidden = day[field] === 0
    segment.style.flexGrow = day[field]
  })
}

previous.addEventListener('click', () => inspect(selected - 1))
next.addEventListener('click', () => inspect(selected + 1))
bars.addEventListener('change', event => inspect(days.findIndex(day => day.date === event.target.value)))
bars.addEventListener('keydown', event => {
  if (event.key !== 'Home' && event.key !== 'End') return
  event.preventDefault()
  inspect(event.key === 'Home' ? 0 : days.length - 1)
  bars.children[selected].querySelector('input').focus()
})

function renderChart() {
  const range = Number($('#range input:checked').value)
  days = history.slice(-range)
  const first = days[0]
  const last = days.at(-1)
  const dates = first.currentYear && last.currentYear ? shortDate : fullDate
  text($('#dates'), dates.formatRange(first.time, last.time))
  let sum = 0n
  let peak = 0
  for (const day of days) {
    sum += day.total
    peak = Math.max(peak, Number(day.total))
  }
  count($('#total'), sum)
  count($('#average'), Number(sum) / range)
  const unit = peak ? 10 ** Math.max(0, Math.floor(Math.log10(peak / 3))) : 1
  const step = Math.ceil(peak / (3 * unit)) * unit
  for (let i = 0; i < 3; i++) text($('.grid').children[i], peak ? axis.format((3 - i) * step) : '')

  // Reuse the radio group on uploads so that keyboard focus survives a live update.
  const focused = bars.contains(document.activeElement)
  bars.dataset.range = range
  while (bars.childElementCount > range) bars.lastElementChild.remove()
  days.forEach((day, i) => {
    const bar = bars.children[i] || bars.appendChild(clone('day'))
    const radio = bar.querySelector('input')
    radio.value = day.date
    const label = `${fullDate.format(day.time)}, ${exact.format(day.total)} tokens`
    radio.setAttribute('aria-label', label)
    radio.title = label
    const fill = bar.querySelector('i')
    fill.style.height = day.total === 0n ? '0' : `max(1px, ${Number(day.total) / (3 * step) * 100}%)`
    text(bar.querySelector('.tick'), String(Number(day.date.slice(-2))))
  })
  const index = days.findIndex(day => day.date === pinned)
  inspect(index === -1 ? days.length - 1 : index)
  if (focused) bars.children[selected].querySelector('input').focus({ preventScroll: true })
}
$('#range').addEventListener('change', renderChart)

function renderHistory(upload) {
  $('#no-history').hidden = !!upload
  for (const selector of ['#range', '#history', '.inspect']) $(selector).hidden = !upload
  if (!upload) return
  const year = new Date().getUTCFullYear()
  history = upload.map(day => ({
    ...day, time: Date.parse(day.date), currentYear: Number(day.date.slice(0, 4)) === year,
    // Individual counts fit in a safe integer; a sum across categories and days need not.
    total: fields.reduce((total, field) => total + BigInt(day[field]), 0n)
  }))
  renderChart()
}

const stamp = $('#stamp')
const synced = $('#synced')
const retry = $('#retry')
let feed
let received
let lateAfter
let waiting = false

function updateStatus(now) {
  const closed = feed.readyState === EventSource.CLOSED
  const disconnected = !navigator.onLine || feed.readyState !== EventSource.OPEN
  const age = Math.max(0, now - received)
  const late = age >= lateAfter
  const status = !navigator.onLine ? 'Offline' : closed ? 'Disconnected'
    : disconnected ? (received !== undefined || waiting ? 'Reconnecting…' : 'Connecting…')
    : waiting ? 'No upload yet' : late ? 'Late' : ''
  text($('#connection'), status)
  text(synced, received === undefined ? '' : `${late ? 'Last upload' : 'Synced'} ${elapsed(age)} ago`)
  retry.hidden = !closed || !navigator.onLine
  stamp.classList.toggle('disconnected', disconnected)
  stamp.classList.toggle('late', late)
  stamp.classList.toggle('current', !disconnected && received !== undefined && !late)
  if (received === undefined) {
    text($('#welcome-title'), waiting ? 'No usage data' : disconnected ? status : 'Waiting for usage data…')
    text($('#welcome-detail'), waiting ? 'The first upload from the Mac will appear here.' : '')
  }
}

function tick() {
  const now = Date.now()
  updateStatus(now)
  if (received !== undefined) updatePlans(now)
}

function onMessage(event) {
  const record = JSON.parse(event.data)
  waiting = record === null
  $('#welcome').hidden = !waiting
  $('#plans').hidden = waiting
  $('.tokens').hidden = waiting
  if (record) {
    received = timestamp(synced, record.receivedAt)
    lateAfter = 3 * record.snapshot.intervalSeconds * 1000
    renderPlans(record.snapshot.plans)
    renderHistory(record.snapshot.days)
  } else {
    received = undefined
    clocks.length = 0
    pinned = null
  }
  tick()
}

function connect() {
  feed = new EventSource('/v1/events')
  feed.onmessage = onMessage
  feed.onerror = feed.onopen = () => updateStatus(Date.now())
  updateStatus(Date.now())
}

// EventSource retries transient failures itself. A terminal HTTP error needs a new stream.
retry.addEventListener('click', connect)
window.addEventListener('offline', tick)
window.addEventListener('online', () => feed.readyState === EventSource.CLOSED ? connect() : tick())
document.addEventListener('visibilitychange', () => { if (!document.hidden) tick() })
connect()
setInterval(tick, 1000)
