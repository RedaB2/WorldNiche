import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const privacy = await readFile(new URL('../../landing-site/privacy.html', import.meta.url), 'utf8');
test('account journal collection and private notes are disclosed', () => {
  assert.match(privacy, /saved status, private notes, first and most recent exploration dates/);
  assert.match(privacy, /Private notes are not sent to OpenAI or shown to friends/);
  assert.match(privacy, /private account journal remains available when sharing is off/);
  assert.match(privacy, /account journal entries and notes, shared explorations/);
  assert.doesNotMatch(privacy, /Your saved countries stay on your device/);
});

test('2.0 separates account sync, photo confirmation and each sharing choice', () => {
  assert.match(privacy, /2\.0 requires Sign in with Apple/);
  assert.match(privacy, /A friend profile is optional/);
  assert.match(privacy, /countries and optional visit dates you select and confirm/);
  assert.match(privacy, /photo identifiers, coordinates or capture timestamps/);
  assert.match(privacy, /Quiz scores &amp; postcards<\/strong> starts off for new profiles/);
  assert.match(privacy, /Opening a new Passport invitation in WorldNiche automatically connects you.*one stamp per visited country/);
  assert.match(privacy, /choose whether to continue with the invitation at sign-in/);
  assert.match(privacy, /Preview pages .* do not redeem the link/);
  assert.match(privacy, /existing and future synced trips/);
  assert.match(privacy, /Repeat visits, dates, cities, ratings, photos, notes, bookmarks and reading history stay private/);
  assert.match(privacy, /Removing or blocking a friend ends access for both/);
  assert.match(privacy, /Older connections<\/strong> keep their existing choices/);
  assert.match(privacy, /older invitation or accepting in 1\.1\.1 doesn’t turn on automatic Passport sharing/);
  assert.match(privacy, /Public Passport links are disabled/);
  assert.match(privacy, /Anyone with a Passport link.*up to seven days/);
  assert.match(privacy, /Manage Passport links.*revoke a link/);
  assert.match(privacy, /may keep copies or cached previews/);
  assert.doesNotMatch(privacy, /New profiles start with exploration sharing on/);
});

test('general OpenAI discovery and consent for personal picks are distinct', () => {
  const section = privacy.match(/<section id="where-next"[^>]*>([\s\S]*?)<\/section>/)?.[1] ?? '';
  assert.match(section, /OpenAI selects the shared collection using only the public country catalog/);
  assert.match(section, /offline and if you decline personal picks/);
  assert.match(section, /tapping <strong>Where next\?<\/strong> offers this choice once/);
  assert.match(section, /automatically use your travel style, visited countries and Journal ranking together/);
  assert.match(section, /Not now.*shared collection/);
  assert.doesNotMatch(section, /Use my rankings/);
  assert.match(section, /Only after you choose <strong>Allow<\/strong>/);
  assert.doesNotMatch(section, /personalize suggestions on your device/);
  assert.match(section, /visited countries, your full country ranking in order, repeat visits, rounded ratings/);
  assert.match(section, /exclude names, account and device IDs, cities, dates, coordinates, notes, photos/);
  assert.match(section, /Picks expire after seven days/);
  assert.match(section, /up to 30 days, longer in limited cases/);
  assert.match(section, /Turn off personal picks for my account/);
  assert.match(section, /Online picks clear when the change syncs/);
  assert.doesNotMatch(privacy, /is used only to moderate/);
});

test('the two OpenAI choices and on-device suggestions have distinct controls', () => {
  assert.match(privacy, /Automatic profile checks.*Check my profile before sharing.*1\.1\.1/);
  assert.match(privacy, /AI partner &amp; data.*Not now/);
  assert.match(privacy, /Changes can trigger a refresh without another spin/);
  assert.match(privacy, /Check in background.*Always access/);
  assert.match(privacy, /never saves or sends coordinates.*Lock Screen/);
  assert.match(privacy, /six suggestions expire seven days.*switching accounts clears/);
  assert.match(privacy, /Saving a card.*permission to add the finished image/);
  assert.match(privacy, /PostHog.*usage and crash reporting disabled/);
});

test('older and new clients distinguish reading privacy, quiz sharing and Passport access', async () => {
  const support = await readFile(new URL('../../landing-site/support.html', import.meta.url), 'utf8');
  for (const page of [privacy, support]) {
    assert.match(page, /guest in 1\.1\.1/);
    assert.match(page, /Share explored countries with friends.*service no longer/);
    assert.match(page, /even with quiz sharing off/);
  }
  const community = await readFile(new URL('../../landing-site/community.html', import.meta.url), 'utf8');
  assert.match(community, /Report review.*Block traveler.*removes any friendship/);
  const deletion = await readFile(new URL('../../landing-site/delete-account.html', import.meta.url), 'utf8');
  assert.match(deletion, /Finish deleting account and data/);
  assert.match(deletion, /unsynced edits.*imported journal backup/);
  assert.match(deletion, /export includes travel entries.*leaves out the images/);
});
