import {day} from './metrics.mjs'

// Never upload fixtures. Stable seed, generated entirely in the preview's browser.
export function syntheticEvents(now) {
  const end = Date.parse(now)
  const first = Math.floor(end / day) * day - 89 * day
  const events = []
  let seed = 785, sessionID = 0
  const random = () => (seed = seed * 16807 % 2147483647) / 2147483647
  const chance = p => random() < p
  const passive = new Set([
    'session_started', 'discover_opened', 'profile_opened', 'invite_created',
    'invite_opened', 'invite_accepted', 'quiz_opened', 'failure', 'crash',
  ])
  function visit(actor, date, signup) {
    const {joined, ...profile} = actor
    const session = 'session-' + ++sessionID
    const [version, build] = date < 45 || (date < 60 && chance(0.3)) ? ['1.1', '16']
      : date < 73 || chance(0.2) ? ['1.1.1', '17'] : ['1.2', '18']
    let time = first + date * day + Math.floor(random() * (day - 240_000))
    function emit(event, operation = '', kind = '') {
      if (time > end) return
      const active = !passive.has(event) && !event.startsWith('onboarding_')
      events.push({...profile, id: 'event-' + events.length, session, version, build, event,
        active, operation, kind, at: new Date(time).toISOString()})
      time += Math.floor(1_000 + random() * 15_000)
    }
    emit('session_started')
    if (signup) {
      emit('onboarding_started')
      if (!chance(.93)) return
      emit('onboarding_discoveries')
      if (chance(.87)) {
        emit('onboarding_friends')
        if (chance(.91)) emit('onboarding_completed')
        else return
      } else emit('onboarding_skipped')
    }
    emit('discover_opened')
    if (chance(.08)) return
    const flow = random()
    const signed = actor.audience === 'account'
    if (flow < .38) {
      emit('globe_spun')
      if (chance(.76)) emit('globe_card_tapped')
      else return
    } else if (flow < .54) {
      emit('atlas_opened')
      if (chance(.47)) emit('atlas_searched')
      if (chance(.72)) emit('atlas_selected')
      else return
    } else if (flow < .79) {
      emit('quiz_requested')
      emit('quiz_opened')
      if (!chance(.78)) return
      emit('quiz_submitted')
      if (chance(.06)) return emit('failure', 'quiz_submit', 'network')
      emit('quiz_completed')
      if (!chance(.42)) return
    } else if (flow < .93 || !signed) {
      emit('journal_opened')
      if (!chance(.73)) return
      emit('note_opened')
      if (chance(.65)) emit('note_saved')
      if (signed && chance(.13)) emit('failure', 'journal_sync', 'network')
      return
    } else if (chance(.72)) {
      emit('profile_opened')
      if (!chance(.41)) return emit('friend_opened')
      emit('invite_requested')
      if (chance(.12)) return emit('failure', 'invite_create', 'rate_limited')
      return emit('invite_created')
    } else {
      emit('invite_opened')
      if (chance(.8)) emit('invite_accepted')
      return
    }
    emit('country_opened')
    if (chance(build === '17' ? .024 : .006)) {
      if (chance(.7)) return emit('crash', 'native_0x6b24', 'SIGTRAP')
      return emit('crash', 'native', 'SIGABRT')
    }
    if (chance(.1)) emit('failure', 'music_load', 'unavailable')
    if (chance(.63)) emit('fact_advanced')
    if (chance(.31)) emit('music_tapped')
    if (chance(.22)) emit('bookmark_added')
    if (chance(.69)) emit('exploration_completed')
  }
  const actors = []
  for (let date = 0; date < 90; date++) {
    const newCount = Math.floor(9 + date * .17 + random() * 8)
    for (let i = 0; i < newCount; i++) {
      actors.push({actor: 'user-' + actors.length, joined: date,
        audience: chance(.62) ? 'account' : 'guest', os: chance(.64) ? '27.0' : '26.5',
        device: chance(.84) ? 'phone' : chance(.55) ? 'duo' : 'tablet'})
    }
    const weight = [.76, .8, .84, 1, 1, 1.07, 1.14][date % 7] * (.83 + .3 * random())
    for (const actor of actors) {
      const age = date - actor.joined
      if (!age || chance(weight * (.071 + .35 * Math.exp(-age / 10)))) {
        visit(actor, date, !age)
        if (age && chance(.28)) visit(actor, date, false)
      }
    }
  }
  return events
}
