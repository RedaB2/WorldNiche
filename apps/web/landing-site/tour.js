(() => {
  'use strict';

  const answers = document.querySelector('.answers');
  const result = document.querySelector('.result');
  const correct = answers.querySelector('[data-answer]');
  const read = document.querySelector('.read');
  const story = document.querySelector('dialog');
  read.addEventListener('click', () => story.showModal());
  story.querySelector('.dismiss').addEventListener('click', () => story.close());
  answers.hidden = false;
  for (const button of answers.children) {
    button.addEventListener('click', () => {
      for (const option of answers.children) {
        option.setAttribute('aria-pressed', String(option === button));
      }
      correct.classList.add('correct');
      read.hidden = typeof story.showModal !== 'function';
      result.textContent = button === correct
        ? 'That’s right! Rabat is the capital of Morocco. Play a new clue each day in WorldNiche.'
        : 'It’s Morocco. In the app, even a wrong answer keeps your daily streak going.';
    });
  }

  // The tour is a sequence of illustrated sections without JavaScript.
  const tablist = document.querySelector('.tabs');
  const tabs = Array.from(tablist.children);
  const panelFor = button => document.getElementById(button.getAttribute('aria-controls'));
  let current = 0;
  function select(index) {
    current = (index + tabs.length) % tabs.length;
    tabs.forEach((tab, i) => {
      tab.tabIndex = i === current ? 0 : -1;
      tab.setAttribute('aria-selected', String(i === current));
      panelFor(tab).hidden = i !== current;
    });
  }

  tabs.forEach((tab, index) => {
    const panel = panelFor(tab);
    panel.setAttribute('role', 'tabpanel');
    panel.setAttribute('aria-labelledby', tab.id);
    panel.tabIndex = 0;
    tab.addEventListener('click', () => select(index));
  });
  tablist.addEventListener('keydown', event => {
    const keys = { ArrowRight: current + 1, ArrowLeft: current - 1, Home: 0, End: tabs.length - 1 };
    if (!Object.hasOwn(keys, event.key) || event.altKey || event.metaKey || event.ctrlKey) return;
    event.preventDefault();
    select(keys[event.key]);
    tabs[current].focus();
  });
  select(0);
  tablist.hidden = false;

  const chapters = document.querySelector('.chapters');
  let start;
  chapters.addEventListener('touchstart', event => {
    start = event.touches.length === 1 ? event.touches[0] : null;
  }, { passive: true });
  chapters.addEventListener('touchcancel', () => { start = null; });
  chapters.addEventListener('touchend', event => {
    if (!start) return;
    const end = event.changedTouches[0];
    const dx = end.clientX - start.clientX;
    const dy = end.clientY - start.clientY;
    if (Math.abs(dx) > Math.max(48, Math.abs(dy) * 2)) select(current - Math.sign(dx));
    start = null;
  });

  const layouts = document.querySelector('.switch');
  function showLayout(selected) {
    for (const button of layouts.children) {
      button.setAttribute('aria-pressed', String(button === selected));
      panelFor(button).hidden = button !== selected;
    }
  }
  for (const button of layouts.children) {
    button.addEventListener('click', () => showLayout(button));
  }
  showLayout(layouts.firstElementChild);
  layouts.hidden = false;
})();
