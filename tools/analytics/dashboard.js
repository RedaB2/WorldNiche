import {prepare, summarize, release, ratio, issue, groups} from './metrics.mjs'
import {syntheticEvents} from './fixture.mjs'
import {readEvents} from './auth.mjs'

const $ = id => document.getElementById(id)
const headings = {overview: 'Product overview', journeys: 'User journeys', reliability: 'Reliability', activity: 'Recent activity'}
const devices = {phone: 'Phone', tablet: 'Tablet', duo: 'Duo'}
const dateFormat = new Intl.DateTimeFormat('en-US', {timeZone: 'UTC', month: 'short', day: 'numeric'})
const date = value => dateFormat.format(value)
const timestamp = value => date(value) + ', ' + new Date(value).toISOString().slice(11, 19)
const count = value => value.toLocaleString('en-US')
const pct = (value, precision = 1) => value == null ? 'N/A' : (value * 100).toFixed(precision) + '%'
const esc = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
const label = value => esc(value).replaceAll('_', ' ').replace(/^./, first => first.toUpperCase())
const empty = message => '<p class="empty">' + message + '</p>'
const action = (view, name) => '<button class="link" data-view="' + view + '">' + name + ' →</button>'
const panel = (title, subtitle, content, extra = '') => `
  <section>
    <div class="panel-header">
      <div><h2>${title}</h2><p>${subtitle}</p></div>
      ${extra}
    </div>
    ${content}
  </section>`
const table = (headers, rows) => `
  <div class="scroll">
    <table>
      <thead><tr>${headers.map(cell => '<th scope="col">' + cell + '</th>').join('')}</tr></thead>
      <tbody>${rows.map(row => '<tr>' + row.map(cell => '<td>' + cell + '</td>').join('') + '</tr>').join('')}</tbody>
    </table>
  </div>`
const bar = rate => `<svg height="8" width="100%" class="bar" aria-hidden="true">
  <rect width="100%" height="8" rx="4"/><rect width="${100 * rate}%" height="8" rx="4"/>
</svg>`
const tag = row => issue(row)
  ? '<span class="tag ' + (row.event === 'crash' ? 'crash">Crash' : 'failure">Error') + '</span>'
  : label(row.event)
const problem = row => label(row.operation) + ' · ' + label(row.kind)
const issueLabel = row => problem(row) + (row.event === 'crash' ? ' · ' + esc(release(row)) : '')
const deviceName = key => Object.hasOwn(devices, key) ? devices[key] : 'Other'
const choose = (id, name, options, value) => `
  <select id="${id}" aria-label="${name}">${Object.entries(options).map(([key, text]) =>
    '<option value="' + key + '"' + (value === key ? ' selected' : '') + '>' + text + '</option>').join('')}</select>`

let events = [], now, summary
let view = 'overview', funnelIndex = 0, issueIndex = 0
let usageMetric = 'dau', issueMetric = 'crashes', eventIndex = 'all', pathFrom = 'all'

function line(points, height, width, limit, offsetX = 0, offsetY = 0) {
  const step = width / (points.length - 1)
  return points.map((value, i) => [offsetX + step * i, offsetY + height * (1 - value / limit)])
}

function stats(items) {
  return '<section class="stats">' + items.map(([title, number, detail, key]) => {
    const values = summary.trend.map(point =>
      key === 'crashFree' && point.sessions ? 1 - point.crashRate : point[key])
    const low = Math.min(...values)
    const high = Math.max(...values)
    const points = line(values.map(v => v - low), 22, 83, high - low || 1, 1, 4)
    return `<div>
      <h3>${title}</h3>
      <div class="metric">${number}
        ${values.some(v => v == null) ? '' : `<svg width="85" height="30" viewBox="0 0 85 30" aria-hidden="true">
          <polyline points="${points.join(' ')}" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/>
        </svg>`}
      </div>
      <p>${detail}</p>
    </div>`
  }).join('') + '</section>'
}

function chart(metric, options, id, title, detail) {
  const values = summary.trend.map(point => point[metric])
  const peak = Math.max(...values, 1)
  const scale = 10 ** Math.max(0, Math.floor(Math.log10(peak / 4)))
  const step = scale * Math.ceil(peak / (4 * scale))
  const points = line(values, 192, 660, step * 4, 52, 14)
  const grid = Array.from({length: 5}, (_, i) => {
    const y = 206 - 48 * i
    return `<text x="39" y="${y + 4}" text-anchor="end">${count(step * i)}</text>
      <path d="M52 ${y}h660" class="gridline"/>`
  })
  const marks = Array.from({length: 6}, (_, i) => Math.round((values.length - 1) * i / 5))
  const width = 660 / (values.length - 1)
  const targets = points.map(([x, y], i) => {
    const left = Math.max(0, Math.min(595, x - 85))
    const top = y > 60 ? y - 47 : y + 14
    const caption = date(summary.trend[i].date) + ' · ' + count(values[i])
    return `<g class="target" tabindex="0" aria-label="${caption}">
      <rect fill="transparent" x="${x - width / 2}" y="0" width="${width}" height="218"/>
      <g class="cursor" pointer-events="none">
        <path d="M${x} 10V206" stroke="currentColor" stroke-dasharray="4 4"/>
        <circle cx="${x}" cy="${y}" r="5"/>
        <rect x="${left}" y="${top}" width="170" height="32" rx="6"/>
        <text x="${left + 85}" y="${top + 21}" text-anchor="middle">${caption}</text>
      </g>
    </g>`
  })
  return panel(title, detail, `
    <div class="scroll">
      <svg viewBox="0 0 750 242" class="chart" aria-label="${options[metric]}">
        <defs><linearGradient id="fade" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stop-color="currentColor" stop-opacity=".23"/>
          <stop offset="1" stop-color="currentColor" stop-opacity=".015"/>
        </linearGradient></defs>
        ${grid.join('')}
        ${marks.map(i => '<text x="' + points[i][0] + '" y="234" text-anchor="middle">' + date(summary.trend[i].date) + '</text>').join('')}
        <polygon fill="url(#fade)" points="52,206 ${points.join(' ')} 712,206"/>
        <polyline points="${points.slice(0, -1).join(' ')}" stroke="currentColor" fill="none" stroke-linejoin="round" stroke-width="2.5"/>
        <polyline points="${points.slice(-2).join(' ')}" stroke="currentColor" fill="none" stroke-dasharray="4 3" stroke-width="2"/>
        <circle cx="712" cy="${points.at(-1)[1]}" r="5"/>
        ${targets.join('')}
      </svg>
    </div>`, choose(id, 'Chart metric', options, metric))
}

function builds(link) {
  return panel('Release health', 'Observed sessions by version and build',
    table(['Release', 'Sessions', 'Errors', 'Crashes', 'Crash-free'], summary.releases.map(r =>
      [esc(r.build), count(r.sessions), count(r.errors), count(r.crashes), pct(1 - r.crashRate, 2)])),
    link ? action('reliability', 'Investigate') : '')
}

function overview() {
  const today = summary.trend.at(-1)
  const cards = stats([
    ['Daily active users', count(today.dau), 'Today so far · UTC', 'dau'],
    ['Weekly active users', count(today.wau), 'Rolling 7 days', 'wau'],
    ['Monthly active users', count(today.mau), 'Rolling 30 days', 'mau'],
    ['Sessions', count(summary.sessions), 'Selected period', 'sessions'],
    ['Crash-free sessions', pct(1 - summary.crashRate, 2), count(summary.crashes) + (summary.crashes === 1 ? ' reported crash' : ' reported crashes'), 'crashFree'],
  ])
  const trend = chart(usageMetric, {dau: 'DAU', wau: 'WAU', mau: 'MAU', sessions: 'Sessions', actions: 'Active actions'},
    'usage', 'Engagement over time', 'Daily observations · Today is partial')
  const retention = panel('Retention', 'Exact-day returns after first observed activity',
    summary.retention.map(r => `<div class="retention">
      <div class="apart"><strong>Day ${r.offset}</strong><b>${pct(r.rate)}</b></div>
      ${bar(r.rate ?? 0)}
      <p>${r.eligible ? count(r.returned) + ' of ' + count(r.eligible) + ' eligible users' : 'No eligible users yet'}</p>
    </div>`).join(''))
  const completion = panel('Journey completion', 'Ordered steps within a single session',
    table(['Journey', 'Started', 'Completed', 'Conversion'], summary.funnels.map((f, index) => [
      '<button class="link" data-flow="' + index + '">' + f.name + ' ↗</button>',
      count(f.counts[0]), count(f.counts.at(-1)), pct(f.rate),
    ])), action('journeys', 'See steps'))
  return cards + `<div class="split">${trend}${retention}</div>
    <div class="columns">${completion}<div class="stack">${builds(true)}${recent(summary.rows, 5)}</div></div>`
}

function journeys() {
  const options = summary.funnels.map((f, index) =>
    `<button data-flow="${index}" aria-pressed="${index === funnelIndex}">${f.name}<span>${pct(f.rate)}</span></button>`)
  const f = summary.funnels[funnelIndex]
  const detail = panel(f.name + ' funnel', 'Share of starting sessions that reached each step in order',
    f.counts[0] ? f.steps.map((name, i) => `
      <div class="step">
        <div class="apart"><strong>${i + 1} · ${label(name)}</strong>
          <span>${count(f.counts[i])} sessions &nbsp; <b>${pct(f.counts[i] / f.counts[0])}</b></span>
        </div>
        ${bar(f.counts[i] / f.counts[0])}
        <p>${i ? count(f.counts[i - 1] - f.counts[i]) + ' dropped since step ' + i : 'Starting sessions'}</p>
      </div>`).join('') : empty('No starts in this segment. Choose another journey or change your filters.'))
  const actions = [...summary.actionCounts.keys()]
  const sources = {all: 'All starting events'}
  actions.forEach((name, i) => { sources[i] = label(name) })
  function transitions(paths, heading, selector = '') {
    if (pathFrom !== 'all') paths = paths.filter(path => path.steps[0] === actions[pathFrom])
    return panel(heading, 'Share of first-step events followed immediately by this path',
      paths.length ? table(['Path', 'Count', 'Share'], paths.slice(0, 12).map(path =>
        [path.steps.map(label).join(' → '), count(path.count), pct(path.rate)])) : empty('No matching paths yet.'), selector)
  }
  return `<div class="split reverse">
    ${panel('Completion', 'Share of sessions reaching the last step', '<div class="journey-list">' + options.join('') + '</div>')}
    ${detail}
    </div>
    <div class="columns">
      ${transitions(summary.pairs, 'Next action', choose('source', 'Start both paths at', sources, pathFrom))}
      ${transitions(summary.triples, 'Common journeys')}
    </div>`
}

function reliability() {
  const cards = stats([
    ['Reported crashes', count(summary.crashes), count(summary.crashUsers) + ' affected users', 'crashes'],
    ['Crash rate', pct(summary.crashRate, 2), 'Of sessions', 'crashRate'],
    ['Nonfatal errors', count(summary.errors), count(summary.errorUsers) + ' affected users', 'errors'],
    ['Error rate', pct(summary.errorRate, 2), 'Of sessions', 'errorRate'],
    ['Affected users', count(summary.affected), 'Any error or crash', 'affected'],
  ])
  const trend = chart(issueMetric, {crashes: 'Crashes', errors: 'Errors', affected: 'Affected users'},
    'incidents', 'Reported issues', 'Daily totals · Today is partial')
  const selectable = summary.issues.map(({latest, rows, users}, index) => [
    `<button class="link" data-issue="${index}" aria-pressed="${index === issueIndex}">${tag(latest)} ${issueLabel(latest)}</button>`,
    count(rows.length), count(users), timestamp(latest.at),
  ])
  const selected = summary.issues[issueIndex]
  const list = panel('Issue groups', 'Select a group for device and release details',
    selected ? table(['Group', 'Events', 'Users', 'Last seen · UTC'], selectable) : empty('No issues reported.'))
  const breakdown = selected ? panel(problem(selected.latest), 'Most affected configurations',
    table(['Version (build)', 'iOS', 'Device', 'Events'],
      groups(selected.rows, row => JSON.stringify([release(row), row.os, row.device]))
        .slice(0, 10).map(([, rows]) => [esc(release(rows[0])), esc(rows[0].os), deviceName(rows[0].device), count(rows.length)]))
  ) : ''
  return cards + `<div class="columns">${trend}${builds(false)}</div>
    <div class="split">${list}${breakdown}</div>` + (selected ? recent(selected.rows, 10, '', true) : '')
}

function recent(rows, limit, extra = '', showPrevious = false) {
  return panel('Latest events', 'Up to ' + limit + ' most recent · UTC',
    table(['Time', 'Event', ...(showPrevious ? ['Previous action'] : []), 'Build', 'iOS', 'Device'],
      rows.slice(-limit).reverse().map(row =>
      [timestamp(row.at), issue(row) ? tag(row) + ' ' + problem(row) : label(row.event),
        ...(showPrevious ? [label(summary.previous.get(row.id) ?? 'N/A')] : []),
        esc(release(row)), esc(row.os), deviceName(row.device)])), extra)
}

function activity() {
  const kinds = groups(summary.rows, row => row.event)
  const options = {all: 'All events'}
  kinds.forEach(([name], index) => { options[index] = label(name) })
  const chosen = kinds[eventIndex]
  const actions = panel('Screens and actions', 'Observed events across all sessions in this segment',
    summary.actionCounts.size ? table(['Event', 'Times'], [...summary.actionCounts].map(([name, total]) =>
      [label(name), count(total)])) : empty('No product actions yet.'))
  return `<div class="split reverse">${actions}
    ${recent(chosen?.[1] ?? summary.rows, 50, choose('event', 'Event type', options, eventIndex))}</div>`
}

function render() {
  for (const tab of document.querySelectorAll('nav button')) {
    tab.setAttribute('aria-current', tab.dataset.view === view ? 'page' : 'false')
  }
  $('heading').textContent = headings[view]
  if (!summary) return
  if (summary.rows.length) {
    $('report').innerHTML = {overview, journeys, reliability, activity}[view]()
  } else {
    $('report').innerHTML = events.length
      ? '<section>No events match this segment. <button class="link" id="reset">Clear filters</button></section>'
      : '<section><h2>No events yet</h2><p>Waiting for opted-in activity. Check project configuration and refresh when data is available.</p></section>'
  }
}

const filters = ['days', 'build', 'audience', 'os', 'device']

function update() {
  issueIndex = 0
  eventIndex = 'all'
  pathFrom = 'all'
  summary = summarize(events, now, Object.fromEntries(filters.map(id => [id, $(id).value])))
  render()
}

function setFilter(id, values, format) {
  const select = $(id)
  const current = select.value
  select.length = 1
  for (const value of [...new Set(values)].sort()) {
    select.add(new Option(format(value), value, false, value === current))
  }
}

async function refresh() {
  summary = null
  events = []
  $('report').innerHTML = '<section>Loading iOS activity…</section>'
  for (const id of [...filters, 'refresh']) $(id).disabled = true
  try {
    const response = await readEvents()
    if ([401, 403].includes(response.status)) {
      $('report').innerHTML = '<section>Owner access expired. Reopen the dashboard from the local launcher.</section>'
      return
    }
    if (response.status === 413) {
      $('report').innerHTML = '<section><h2>Too many events</h2><p>The query exceeded the local dashboard limit. Open the private PostHog console to inspect the full period.</p></section>'
      return
    }
    if (!response.ok) throw new Error('Query failed')
    const data = await response.json()
    const synthetic = data.mode === 'synthetic'
    if (!synthetic && data.mode !== 'posthog') throw new Error('Unknown source')
    now = data.now
    events = prepare(synthetic ? syntheticEvents(now) : data.events, now)
    $('asof').textContent = 'iOS · ' + timestamp(Date.parse(now)) + ' UTC · Today is partial'
    $('mode').textContent = synthetic ? 'Synthetic data' : 'PostHog'
    setFilter('build', events.map(release), value => value)
    setFilter('os', events.map(row => row.os), value => 'iOS ' + value)
    setFilter('device', events.map(row => row.device), deviceName)
    update()
  } catch {
    $('report').innerHTML = '<section><h2>Could not load events</h2><p>Check the local dashboard server and project access, then refresh.</p></section>'
  } finally {
    for (const id of [...filters, 'refresh']) $(id).disabled = false
  }
}

document.addEventListener('click', event => {
  const button = event.target.closest('button')
  if (!button) return
  const {flow, issue, view: destination, guide} = button.dataset
  if (button.id === 'help' || guide !== undefined) return $('guide-title').closest('dialog').showModal()
  if (button.id === 'refresh') return refresh()
  if (button.id === 'reset' && summary) {
    for (const id of filters) $(id).selectedIndex = 0
    $('days').value = '30'
    return update()
  }
  if (issue !== undefined) {
    issueIndex = Number(issue)
    render()
    document.querySelector('[data-issue][aria-pressed="true"]').focus({preventScroll: true})
  }
  if (destination || flow !== undefined) {
    const previous = view
    view = destination ?? 'journeys'
    if (flow !== undefined) funnelIndex = Number(flow)
    render()
    if (view !== previous) window.scrollTo(0, 0)
    if (flow !== undefined) document.querySelector('[data-flow][aria-pressed="true"]').focus({preventScroll: true})
  }
})

document.addEventListener('change', event => {
  const {id, value} = event.target
  if (!summary) return
  if (filters.includes(id)) return update()
  if (id === 'usage') usageMetric = value
  if (id === 'incidents') issueMetric = value
  if (id === 'event') eventIndex = value
  if (id === 'source') pathFrom = value
  render()
  $(id).focus({preventScroll: true})
})

refresh()
