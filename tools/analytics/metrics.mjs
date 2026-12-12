// All time arithmetic uses UTC days. Queries work on the same event contract in both modes.
export const day = 86_400_000
export const journeys = {
  Discovery: ['discover_opened', 'globe_spun', 'country_opened', 'exploration_completed'],
  Atlas: ['atlas_opened', 'atlas_selected', 'country_opened'],
  Quiz: ['quiz_opened', 'quiz_submitted', 'quiz_completed'],
  Journal: ['journal_opened', 'note_opened', 'note_saved'],
  Friends: ['profile_opened', 'invite_requested', 'invite_created'],
  Invitation: ['invite_opened', 'invite_accepted'],
  Onboarding: ['onboarding_started', 'onboarding_discoveries', 'onboarding_friends', 'onboarding_completed'],
}

export const ratio = (part, whole) => whole ? part / whole : null
export const release = row => row.version + ' (' + row.build + ')'
export const issue = row => row.event === 'failure' || row.event === 'crash'
const issueKey = row => JSON.stringify([
  row.event, row.operation, row.kind,
  // Instruction offsets are only comparable within a release.
  row.event === 'crash' ? release(row) : '',
])
const sessionKey = row => row.sessionKey
const userCount = rows => new Set(rows.map(row => row.actor)).size
const sessionCount = rows => new Set(rows.map(sessionKey)).size
const product = row => row.event !== 'session_started' && !issue(row)
const active = row => product(row) && row.active === true

export function groups(rows, key) {
  const buckets = new Map()
  for (const row of rows) {
    const name = key(row)
    if (!buckets.has(name)) buckets.set(name, [])
    buckets.get(name).push(row)
  }
  return [...buckets].sort((a, b) => b[1].length - a[1].length)
}

export function prepare(events, now) {
  const end = Date.parse(now)
  if (!Number.isFinite(end)) throw new Error('Missing query time')
  const seen = new Set()
  const rows = []
  for (const event of events) {
    const at = Date.parse(event.at)
    if (!event.id || !event.actor || !event.session || !Number.isFinite(at)) {
      throw new Error('Invalid event')
    }
    if (seen.has(event.id) || at > end) continue
    seen.add(event.id)
    rows.push({...event, at, sessionKey: JSON.stringify([event.actor, event.session]), date: Math.floor(at / day) * day})
  }
  return rows.sort((a, b) => a.at - b.at)
}

// The cohort's return day must be complete. The first observed day can predate the chart.
function retention(activity, start, today) {
  const first = new Map()
  for (const [date, actors] of activity) {
    for (const actor of actors) {
      if (!first.has(actor)) first.set(actor, date)
    }
  }
  return [1, 7, 30].map(offset => {
    let eligible = 0, returned = 0
    for (const [actor, date] of first) {
      const target = date + offset * day
      if (target < start || target >= today) continue
      eligible++
      if (activity.get(target)?.has(actor)) returned++
    }
    return {offset, eligible, returned, rate: ratio(returned, eligible)}
  })
}

function health(rows) {
  const sessions = sessionCount(rows)
  const errors = rows.filter(row => row.event === 'failure')
  const crashes = rows.filter(row => row.event === 'crash')
  return {
    actions: rows.filter(active).length,
    sessions, users: userCount(rows), affected: userCount(rows.filter(issue)),
    errors: errors.length, errorUsers: userCount(errors), errorRate: ratio(sessionCount(errors), sessions),
    crashes: crashes.length, crashUsers: userCount(crashes), crashRate: ratio(sessionCount(crashes), sessions),
  }
}

function behavior(rows) {
  const actions = rows.filter(product)
  const actionCounts = new Map(groups(actions, row => row.event).map(([event, matches]) => [event, matches.length]))
  const sessions = groups(actions, sessionKey).map(([, matches]) => matches.map(row => row.event))
  const funnels = Object.entries(journeys).map(([name, steps]) => {
    const counts = steps.map(() => 0)
    for (const events of sessions) {
      let step = 0
      for (const event of events) {
        if (event === steps[step]) {
          counts[step]++
          step++
          if (step === steps.length) break
        }
      }
    }
    return {name, steps, counts, rate: ratio(counts.at(-1), counts[0])}
  })
  function paths(length) {
    const counts = new Map()
    for (const events of sessions) {
      for (let i = 0; i <= events.length - length; i++) {
        const key = events.slice(i, i + length).join(' ')
        counts.set(key, (counts.get(key) ?? 0) + 1)
      }
    }
    return [...counts].sort((a, b) => b[1] - a[1]).map(([key, count]) => {
      const steps = key.split(' ')
      return {steps, count, rate: count / actionCounts.get(steps[0])}
    })
  }
  return {actionCounts, funnels, pairs: paths(2), triples: paths(3)}
}

// Bound the context to one observed session and the current filters.
function previousActions(rows) {
  const latest = new Map()
  const before = new Map()
  for (const row of rows) {
    if (product(row)) latest.set(row.sessionKey, row.event)
    if (issue(row) && latest.has(row.sessionKey)) before.set(row.id, latest.get(row.sessionKey))
  }
  return before
}

export function summarize(events, now, {days = 30, build, audience, os, device} = {}) {
  const today = Math.floor(Date.parse(now) / day) * day
  const start = today - (days - 1) * day
  const filtered = events.filter(row =>
    (!build || release(row) === build) && (!audience || row.audience === audience)
    && (!os || row.os === os) && (!device || row.device === device))
  const rows = filtered.filter(row => row.date >= start)
  const byDate = new Map(groups(rows, row => row.date))
  const activity = new Map()
  for (const row of filtered) {
    if (!active(row)) continue
    if (!activity.has(row.date)) activity.set(row.date, new Set())
    activity.get(row.date).add(row.actor)
  }
  function unique(date, days) {
    const users = new Set()
    for (let i = 0; i < days; i++) {
      for (const actor of activity.get(date - i * day) ?? []) users.add(actor)
    }
    return users.size
  }
  const trend = Array.from({length: days}, (_, i) => {
    const date = start + day * i
    return {date, dau: unique(date, 1), wau: unique(date, 7), mau: unique(date, 30),
      ...health(byDate.get(date) ?? [])}
  })
  const releases = groups(rows, release).map(([build, matches]) => ({build, ...health(matches)}))
  const issues = groups(rows.filter(issue), issueKey)
    .map(([, matches]) => ({rows: matches, latest: matches.at(-1), users: userCount(matches)}))
  return {rows, trend, releases, issues, previous: previousActions(rows), retention: retention(activity, start, today),
    ...health(rows), ...behavior(rows)}
}
