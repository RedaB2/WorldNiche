// No tracking, API requests, cookies, analytics, or profile lookup on this page.
const match = /^\/invite\/([0-9a-f]{64})\/?$/.exec(window.location.pathname);
const button = document.getElementById('open-app');
if (match) {
  button.href = `worldniche://invite/${match[1]}`;
  button.hidden = false;
  document.getElementById('eyebrow').textContent = 'A FRIEND INVITED YOU';
  document.getElementById('message').textContent = 'Only continue if you want to connect. You’ll need a friend profile. If you both use 2.0, a new Passport connection shares countries from past and future synced trips, even with quiz sharing off.';
  document.getElementById('connection-note').hidden = false;
} else if (window.location.pathname !== '/') {
  document.getElementById('eyebrow').textContent = 'LET’S FIND YOUR FRIEND';
  document.getElementById('message').textContent = 'This invitation link is incomplete. Ask your friend for a new one.';
}
