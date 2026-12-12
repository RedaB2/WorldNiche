import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {test} from 'node:test'
import {day, journeys, prepare, summarize} from './metrics.mjs'
import {syntheticEvents} from './fixture.mjs'

const now = '2026-12-11T22:00:00Z'
let sequence = 0
function row(extra = {}) {
  return {
    id: 'unique-' + ++sequence, at: now, actor: 'a', session: 's', audience: 'guest',
    event: 'globe_spun', active: true, version: '1.2', build: '18', os: '27.0', device: 'phone',
    operation: '', kind: '', ...extra,
  }
}
const ago = days => new Date(Date.parse(now) - days * day).toISOString()
const report = (events, filters) => summarize(prepare(events, now), now, filters)

test('daily users deduplicate retries and launches, ignore diagnostics and use UTC boundaries', () => {
  const same = row()
  const result = report([
    same, same, row({session: 'second'}), row({event: 'session_started', actor: 'b', active: false}),
    row({event: 'failure', actor: 'c'}), row({event: 'crash', actor: 'd'}),
    row({event: 'discover_opened', actor: 'e', active: false}),
    row({actor: 'f', at: '2026-12-10T17:59:59.999-06:00'}),
    row({actor: 'g', at: '2026-12-10T18:00:00.000-06:00'}),
    row({actor: 'future', at: ago(-1)}),
  ])
  assert.equal(result.rows.length, 8)
  assert.equal(result.trend.at(-2).dau, 1)
  assert.equal(result.trend.at(-1).dau, 2)
  assert.equal(result.trend.at(-1).actions, 3)
  assert.equal(result.sessions, 8)
  assert.equal(result.actionCounts.get('globe_spun'), 4)
})

test('rolling windows use older history and count identities once, even when the range is short', () => {
  const result = report([row(), row({at: ago(6)}), row({actor: 'b', at: ago(6)}),
    row({actor: 'c', at: ago(7)}), row({actor: 'd', at: ago(29)}), row({actor: 'e', at: ago(30)})], {days: 7})
  const {dau, wau, mau} = result.trend.at(-1)
  assert.deepEqual([dau, wau, mau], [1, 2, 4])
  assert.equal(result.trend.length, 7)
  assert.equal(result.trend.at(-2).mau, 5)
  assert.equal(result.sessions, 2)
})

test('retention counts exact, complete return days, including targets at the range start', () => {
  const events = [
    row({at: ago(8)}), row({at: ago(1)}), row({at: ago(1)}),
    row({actor: 'b', at: ago(13)}), row({actor: 'b', at: ago(5)}),
    row({actor: 'c', at: ago(7)}), row({actor: 'c'}),
    row({actor: 'd', at: ago(14)}), row({actor: 'd', at: ago(7)}),
    row({actor: 'e', at: ago(2)}), row({actor: 'e', at: ago(1)}),
  ]
  const result = report(events, {days: 7})
  assert.deepEqual(result.retention, [
    {offset: 1, eligible: 2, returned: 1, rate: .5},
    {offset: 7, eligible: 2, returned: 1, rate: .5},
    {offset: 30, eligible: 0, returned: 0, rate: null},
  ])
})

test('funnels require order and matching session and actor, paths count consecutive occurrences', () => {
  const events = ['quiz_opened', 'quiz_submitted', 'failure', 'quiz_submitted', 'quiz_completed',
    'quiz_opened', 'quiz_submitted', 'quiz_completed'].map(event => row({event}))
  events.push(row({actor: 'b', event: 'quiz_opened'}), row({actor: 'b', event: 'quiz_completed'}),
    row({actor: 'b', event: 'quiz_submitted'}), row({session: 'other', event: 'quiz_completed'}),
    row({actor: 'c', event: 'quiz_completed'}))
  const result = report(events)
  assert.deepEqual(result.funnels.find(f => f.name === 'Quiz').counts, [2, 2, 1])
  assert.deepEqual(result.pairs[0], {steps: ['quiz_opened', 'quiz_submitted'], count: 2, rate: 2 / 3})
  assert.ok(result.triples.some(path => path.steps.join() === journeys.Quiz.join() && path.count === 1))
})

test('diagnostics separate events, affected users, and affected sessions per build', () => {
  const crash = row({event: 'crash', operation: 'native_0x6b24', kind: 'SIGTRAP', active: false})
  const events = [crash, crash, {...crash, id: 'second', build: '19', session: 's2'},
    row({event: 'failure'}), row({event: 'failure'}), row({actor: 'b'})]
  const result = report(events)
  assert.deepEqual([result.sessions, result.errors, result.crashes], [3, 2, 2])
  assert.deepEqual([result.affected, result.errorUsers, result.crashUsers], [1, 1, 1])
  assert.equal(result.errorRate, 1 / 3)
  assert.equal(result.crashRate, 2 / 3)
  assert.equal(result.issues.length, 3)
  assert.equal(result.releases[0].crashRate, .5)
  assert.equal(result.releases[1].crashRate, 1)
})

test('previous actions exclude other actors, sessions, diagnostics and filtered events', () => {
  const failure = row({event: 'failure', active: false})
  const before = report([
    row({event: 'quiz_submitted'}), row({actor: 'someone else'}), row({session: 'other'}),
    row({event: 'crash', active: false}), row({at: ago(10)}), failure,
    row({event: 'failure', actor: 'c', active: false, id: 'other'}),
  ], {days: 7}).previous
  assert.equal(before.get(failure.id), 'quiz_submitted')
  assert.equal(before.has('other'), false)
})

test('filters narrow every measurement and empty results preserve unavailable rates', () => {
  const events = [row({audience: 'account'}), row({build: '17'}), row({os: '26.1'}), row({device: 'duo'})]
  const filter = {audience: 'guest', build: '1.2 (18)', os: '27.0', device: 'phone'}
  const empty = report(events, filter)
  assert.equal(empty.sessions, 0)
  assert.equal(empty.errorRate, null)
  assert.equal(empty.trend.at(-1).mau, 0)
  assert.ok(empty.funnels.every(f => f.rate === null))
  assert.equal(report([...events, row()], filter).sessions, 1)
  assert.throws(() => prepare([row({at: 'bad'})], now))
})

test('synthetic journeys use native event names and exercise the same metric queries as live data', () => {
  const schema = JSON.parse(readFileSync(new URL('./schema.json', import.meta.url), 'utf8'))
  const allowed = {...schema.events, failure: false, crash: false, session_started: false}
  const fixture = syntheticEvents(now)
  for (const row of fixture) {
    assert.equal(row.active, allowed[row.event], row.event)
    if (row.event === 'crash') assert.ok(schema.crashes.includes(row.kind))
    if (row.event === 'failure') {
      assert.ok(schema.operations.includes(row.operation))
      assert.ok(schema.failures.includes(row.kind))
    }
  }
  const result = report(fixture)
  assert.deepEqual(result.trend.slice(-2).map(row => row.dau), [231, 208])
  assert.ok(result.funnels.every(f => f.rate > 0 && f.rate < 1))
  assert.ok(result.retention.every(r => r.rate > 0 && r.rate < 1))
  assert.ok(result.errors > 0 && result.crashes > 0)
  assert.ok(result.releases.length > 1)
})
