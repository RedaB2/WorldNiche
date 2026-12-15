import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, stat } from 'node:fs/promises';
import vm from 'node:vm';

const landing = new URL('../../landing-site/', import.meta.url);
const html = await readFile(new URL('index.html', landing), 'utf8');
const script = await readFile(new URL('tour.js', landing), 'utf8');
const { apple, website } = JSON.parse(await readFile(new URL('../../../../ops/production.json', import.meta.url)));

test('Passport leads with Watch preview, one official badge and direct Download links', () => {
  const store = `https://apps.apple.com/app/id${apple.appID}`;
  assert.match(html, /<script\b[^>]*src="\/landing\/tour\.js[?"]/);
  const closing = html.split('id="together"')[1].split('</section>')[0];
  const header = html.split('</header>')[0];
  const hero = html.split('class="hero"')[1].split('</section>')[0];
  assert.doesNotMatch(html, /Current app|Already have the app|How to update/i);
  assert.match(closing, /Explore 195 countries/);
  for (const section of [header, closing]) {
    assert.ok(section.includes(`<a class="download" href="${store}">Download</a>`));
  }
  assert.equal(html.match(/download-on-the-app-store\.svg/g)?.length, 1);
  assert.ok(hero.includes(`<a class="store" href="${store}"><img src="/landing/assets/download-on-the-app-store.svg"`));
  assert.match(hero, /alt="Download on the App Store"/);
  assert.match(hero, /Passport for iPhone/);
  assert.match(hero, /Collect a stamp for every country you visit/);
  assert.match(hero, /passport\.webp[^>]*fetchpriority="high"/);
  assert.doesNotMatch(hero, /discover\.webp|quiz/i);
  assert.match(hero, /data-device="iphone" href="\/landing\/assets\/app-demo\.mp4[^"]*">.*Watch preview<\/a>\s*<a class="store"/);
  assert.match(html, /WorldNiche requires Sign in with Apple/);
});

test('homepage and metadata describe available features without prelaunch language', () => {
  assert.doesNotMatch(html, /\bcoming\b|future update|next WorldNiche update|in development|will require|when available/i);
  const features = html.replace(/<dialog id="film"[\s\S]*?<\/dialog>/, '')
    .replace('Watch preview', '').replace('preview the postcard', '');
  assert.doesNotMatch(features, /\bpreview\b/i);
});

test('Support keeps the in-place update guide and earlier journal instructions', async () => {
  assert.match(html, /href="\/support">Support/);
  const support = await readFile(new URL('support.html', landing), 'utf8');
  const guide = support.match(/<section id="update"[^>]*>([\s\S]*?)<\/section>/)?.[1];
  assert.ok(guide?.includes(`href="https://apps.apple.com/app/id${apple.appID}"`));
  assert.match(guide, /Keep the app installed/);
  assert.match(guide, /tap <strong>Update<\/strong>\./);
  assert.doesNotMatch(guide, /when available|coming soon|future update/i);
  assert.match(guide, /same Apple Account/);
  assert.match(guide, /Explore[\s\S]*bookmark[\s\S]*Saved[\s\S]*Notes[\s\S]*Explored/);
  assert.match(guide, /Later in Settings[\s\S]*Import earlier journal/);
  assert.match(guide, /Imported notes, bookmarks and reading history stay on this device/);
  assert.match(guide, /Passport → Log visit/);
  assert.match(guide, /Profile → Settings → Take the tour/);
  assert.match(support, /requires Sign in with Apple/);
  assert.doesNotMatch(support, /local journal work without one/);
  assert.match(support, /href="\/support#contact"/);
  assert.match(support, /<section id="contact"/);
});

test('download copy and social previews omit release numbers and pricing', () => {
  const copy = html.replace(/<[^>]*>/g, ' ');
  const labels = Array.from(html.matchAll(/\b(?:alt|aria-label|content)="([^"]*)"/g), match => match[1]);
  for (const text of [copy, ...labels]) {
    assert.doesNotMatch(text, /\bv?\d+\.\d+\b|\b(?:free|gratis|no cost)\b|\$\d/i);
  }
  assert.doesNotMatch(html, /"(?:isAccessibleForFree|price|priceCurrency|offers|softwareVersion)"/i);
});

test('the social image and every responsive image source resolve to local assets', async () => {
  const social = new URL(html.match(/property="og:image"[^>]*content="([^"]+)"/)[1]);
  assert.equal(social.origin, website.url);
  assert.match(html, /property="og:description" content="[^"]*Passport stamps/);
  assert.match(html, /property="og:image:alt" content="WorldNiche Passport on iPhone/);
  assert.match(html, /name="description" content="[^"]*Passport[^"]*travel journal/);
  assert.equal(html.match(/name="twitter:image" content="([^"]+)"/)[1], social.href);
  const paths = new Set([social.pathname]);
  for (const [tag] of html.matchAll(/<(?:img|source)\b[^>]*>/g)) {
    if (tag.includes('type="video/')) continue;
    for (const [, value] of tag.matchAll(/\s(?:src|srcset)="([^"]+)"/g)) {
      for (const candidate of value.split(',')) paths.add(candidate.trim().split(/\s/)[0]);
    }
  }
  for (const path of paths) {
    assert.match(path, /^\/landing\/assets\//);
    const file = await stat(new URL(path.slice('/landing/'.length), landing));
    assert.ok(file.isFile() && file.size > 0, path);
  }
});

function setup() {
  const panels = new Map();
  const document = { getElementById: id => panels.get(id) };
  function element(tag = '') {
    const attrs = {};
    for (const [, name, value] of tag.matchAll(/([\w-]+)="([^"]*)"/g)) attrs[name] = value;
    const listeners = {};
    return {
      id: attrs.id, hidden: true, classList: new Set(),
      addEventListener(name, handler) { listeners[name] = handler; },
      emit(name, event) { listeners[name](event); },
      focus() { document.activeElement = this; },
      getAttribute(key) { return attrs[key]; },
      setAttribute(key, value) { attrs[key] = value; },
    };
  }
  // Keep the real button order, answer and panel references from the page.
  function group(name) {
    const markup = html.split(`class="${name}"`)[1].split('</div>')[0];
    const children = [...markup.matchAll(/<button\b[^>]*>/g)].map(([tag]) => {
      const button = element(tag);
      const id = button.getAttribute('aria-controls');
      if (id && html.includes(`id="${id}"`)) panels.set(id, { ...element(), hidden: false });
      if (tag.includes('data-answer')) button.correct = true;
      return button;
    });
    return { ...element(), children, firstElementChild: children[0] };
  }
  const answers = group('answers'), tabs = group('tabs'), layouts = group('switch');
  const result = element(), read = element(), dismiss = element(), chapters = element();
  const story = {
    showModal() { this.open = true; }, close() { this.open = false; },
    querySelector: selector => selector === '.dismiss' && dismiss,
  };
  answers.querySelector = selector => selector === '[data-answer]' && answers.children.find(b => b.correct);
  document.querySelector = selector => ({
    '.answers': answers, '.result': result, '.read': read, dialog: story,
    '.tabs': tabs, '.chapters': chapters, '.switch': layouts,
  })[selector];
  vm.runInNewContext(script, { document });
  return { answers, result, read, story, dismiss, tabs, chapters, layouts, panels, document };
}

test('either quiz outcome reveals the answer and opens the country story on request', () => {
  const { answers, result, read, story, dismiss } = setup();
  assert.equal(answers.hidden, false);
  assert.equal(read.hidden, true);
  const correct = answers.children.find(b => b.correct);
  const wrong = answers.children.find(b => !b.correct);
  wrong.emit('click');
  const feedback = result.textContent;
  assert.match(feedback, /Morocco/);
  assert.ok(correct.classList.has('correct'));
  assert.equal(read.hidden, false);
  correct.emit('click');
  assert.notEqual(result.textContent, feedback);
  assert.match(result.textContent, /Morocco/);
  assert.equal(wrong.getAttribute('aria-pressed'), 'false');
  assert.equal(correct.getAttribute('aria-pressed'), 'true');
  read.emit('click');
  assert.equal(story.open, true);
  dismiss.emit('click');
  assert.equal(story.open, false);
});

test('travel tabs synchronize keyboard focus, selection and the visible chapter', () => {
  const { tabs, panels, document } = setup();
  assert.equal(tabs.hidden, false);
  assert.deepEqual(tabs.children.map(tab => tab.getAttribute('aria-controls')),
    ['log', 'journal', 'ranking', 'postcard', 'explore']);
  function selected(index) {
    tabs.children.forEach((tab, i) => {
      const panel = panels.get(tab.getAttribute('aria-controls'));
      assert.equal(panel.getAttribute('aria-labelledby'), tab.id);
      assert.equal(panel.getAttribute('role'), 'tabpanel');
      assert.equal(panel.hidden, i !== index);
      assert.equal(tab.tabIndex, i === index ? 0 : -1);
      assert.equal(tab.getAttribute('aria-selected'), String(i === index));
    });
  }
  selected(0);
  tabs.children[1].emit('click');
  selected(1);
  const last = tabs.children.length - 1;
  for (const [key, index] of [['End', last], ['ArrowRight', 0], ['ArrowLeft', last], ['Home', 0]]) {
    let prevented = false;
    tabs.emit('keydown', { key, preventDefault() { prevented = true; } });
    assert.ok(prevented);
    assert.equal(document.activeElement, tabs.children[index]);
    selected(index);
  }
  tabs.emit('keydown', { key: 'ArrowRight', altKey: true });
  selected(0);
});

test('a horizontal swipe changes chapters while a vertical scroll keeps the current one', () => {
  const { chapters, tabs } = setup();
  const swipe = (clientX, clientY) => {
    chapters.emit('touchstart', { touches: [{ clientX: 150, clientY: 200 }] });
    chapters.emit('touchend', { changedTouches: [{ clientX, clientY }] });
  };
  chapters.emit('touchstart', { touches: [{ clientX: 150, clientY: 200 }] });
  chapters.emit('touchcancel');
  chapters.emit('touchend', { changedTouches: [{ clientX: 40, clientY: 215 }] });
  assert.equal(tabs.children[0].tabIndex, 0);
  swipe(40, 215);
  assert.equal(tabs.children[1].tabIndex, 0);
  swipe(70, 400);
  assert.equal(tabs.children[1].tabIndex, 0);
  swipe(270, 200);
  assert.equal(tabs.children[0].tabIndex, 0);
});

test('the Duo switch shows only the pressed screen', () => {
  const { layouts, panels } = setup();
  assert.equal(layouts.hidden, false);
  const [passport, journal, explore] = layouts.children;
  assert.equal(passport.getAttribute('aria-controls'), 'duo-passport');
  for (const button of [null, journal, explore, passport]) {
    button?.emit('click');
    for (const option of layouts.children) {
      const current = option === (button ?? passport);
      assert.equal(panels.get(option.getAttribute('aria-controls')).hidden, !current);
      assert.equal(option.getAttribute('aria-pressed'), String(current));
    }
  }
});
