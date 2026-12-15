import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import { createHash } from 'node:crypto';

const script = await readFile(new URL('../../landing-site/friends.js', import.meta.url), 'utf8');
function setup({ reduced = false, observer = true, hidden = false } = {}) {
  const element = () => ({
    listeners: {}, hidden: true, textContent: '', dataset: {},
    addEventListener(name, fn) { this.listeners[name] = fn; },
    emit(name, event = {}) { this.listeners[name]?.(event); },
  });
  const scene = element(), status = element(), replay = element(), envelope = element();
  scene.querySelector = selector => ({ '.connection-status': status, '.connection-replay': replay, '.connection-envelope': envelope })[selector];
  const motion = Object.assign(element(), { matches: reduced });
  const document = Object.assign(element(), { hidden, getElementById: () => scene });
  let intersection;
  const context = { document, window: { matchMedia: () => motion } };
  if (observer) context.IntersectionObserver = class {
    constructor(callback) { intersection = callback; }
    observe() {}
  };
  vm.runInNewContext(script, context);
  return {
    scene, status, replay, envelope, motion, document,
    visible(value) { intersection?.([{ isIntersecting: value, intersectionRatio: value ? 1 : 0 }]); },
    end() { envelope.emit('animationend', { animationName: 'deliver-invite' }); },
  };
}

test('the invite plays once in view, completes, and only replays on request', () => {
  const s = setup();
  assert.equal(s.scene.dataset.state, 'waiting');
  s.visible(true);
  assert.equal(s.scene.dataset.state, 'sending');
  assert.equal(s.replay.hidden, true);
  s.end();
  assert.equal(s.scene.dataset.state, 'connected');
  assert.equal(s.status.textContent, 'Connected Passports');
  s.visible(false); s.visible(true);
  assert.equal(s.scene.dataset.state, 'connected');
  s.replay.emit('click');
  assert.equal(s.scene.dataset.state, 'sending');
});

test('Reduce Motion shows the completed connection and never starts the invite', () => {
  const s = setup({ reduced: true });
  s.visible(true); s.replay.emit('click');
  assert.equal(s.scene.dataset.state, 'connected');
  assert.equal(s.replay.hidden, true);
  const live = setup();
  live.visible(true);
  live.motion.matches = true;
  live.motion.emit('change');
  assert.equal(live.scene.dataset.state, 'connected');
  assert.equal(live.replay.hidden, true);
});

test('leaving the section or hiding the tab finishes active motion', () => {
  const s = setup(); s.visible(true); s.visible(false);
  assert.equal(s.scene.dataset.state, 'connected');
  const cancelled = setup();
  cancelled.visible(true);
  cancelled.envelope.emit('animationcancel');
  assert.equal(cancelled.scene.dataset.state, 'connected');
  assert.equal(cancelled.replay.hidden, false);
  const hidden = setup({ hidden: true }); hidden.visible(true);
  assert.equal(hidden.scene.dataset.state, 'waiting');
  hidden.document.hidden = false; hidden.document.emit('visibilitychange');
  assert.equal(hidden.scene.dataset.state, 'sending');
  hidden.document.hidden = true; hidden.document.emit('visibilitychange');
  assert.equal(hidden.scene.dataset.state, 'connected');
});

test('older browsers keep the complete illustration and a working explicit replay', () => {
  const s = setup({ observer: false });
  assert.equal(s.scene.dataset.state, 'connected');
  assert.equal(s.replay.hidden, false);
  s.replay.emit('click'); s.end();
  assert.equal(s.scene.dataset.state, 'connected');
});

test('the invitation appears alongside a real friend Passport and optimized onboarding portraits', async () => {
  const html = await readFile(new URL('../../landing-site/index.html', import.meta.url), 'utf8');
  assert.match(html, /id="friend-invite" data-state="connected"/);
  assert.match(html, /src="\/landing\/friends.js/);
  assert.match(html, /src="\/landing\/assets\/friends.webp/);
  assert.match(html, /notes, photos and reading history stay private/);
  const styles = await readFile(new URL('../../landing-site/style.css', import.meta.url), 'utf8');
  assert.match(styles, /@media \(prefers-reduced-motion: no-preference\) {\s*\[data-state="sending"\] .connection-envelope { animation: deliver-invite/);
  const originals = {'ari': '2ac60b3e1d243478a04848589cc3d9cdf59a7968c66609ab865c8b616b270790', 'sam': 'edde50572160077822b6fe0a50837facff07046be876fedb4757daf474e8ac59'};
  for (const [name, hash] of Object.entries(originals)) {
    const web = await readFile(new URL(`../../landing-site/assets/friend-${name}.webp`, import.meta.url));
    assert.ok(html.includes(`friend-${name}.webp`));
    assert.ok(web.length < 30000);
    assert.equal(createHash('sha256').update(web).digest('hex'), hash);
  }
});
