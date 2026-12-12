import {strict as assert} from 'node:assert'
import {test} from 'node:test'

function tab(t, hash, authorize = true) {
  const calls = []
  globalThis.location = {hash}
  globalThis.history = {replaceState(...args) { calls.push(args) }}
  t.mock.method(globalThis, 'fetch', async (path, options) => {
    assert.equal(options.credentials, 'omit')
    assert.equal(options.cache, 'no-store')
    assert.equal(options.redirect, 'error')
    calls.push([path, options.method ?? 'GET', options.headers.Authorization])
    if (path === '/api/open' && authorize) return Response.json({token: 'fixture-session'})
    return new Response(null, {status: options.headers.Authorization === 'Bearer fixture-session' ? 200 : 403})
  })
  t.after(() => {
    delete globalThis.location
    delete globalThis.history
  })
  return calls
}

test('the launcher fragment is removed before exchange and is never sent to the events endpoint', async t => {
  const calls = tab(t, '#fixture-ticket')
  const {readEvents} = await import('./auth.mjs?launcher')
  assert.equal((await readEvents()).status, 200)
  assert.equal((await readEvents()).status, 200)
  assert.deepEqual(calls, [
    [null, '', '/'],
    ['/api/open', 'POST', 'Bearer fixture-ticket'],
    ['/api/events', 'GET', 'Bearer fixture-session'],
    ['/api/events', 'GET', 'Bearer fixture-session'],
  ])
})

test('a direct visit has no session and cannot inherit another tab’s credentials', async t => {
  const calls = tab(t, '')
  const {readEvents} = await import('./auth.mjs?direct')
  assert.equal((await readEvents()).status, 403)
  assert.deepEqual(calls, [['/api/events', 'GET', undefined]])
})

test('denied launch does not fetch events with the rejected ticket', async t => {
  const calls = tab(t, '#rejected-ticket', false)
  const {readEvents} = await import('./auth.mjs?denied')
  assert.equal((await readEvents()).status, 403)
  assert.deepEqual(calls, [[null, '', '/'], ['/api/open', 'POST', 'Bearer rejected-ticket']])
})
