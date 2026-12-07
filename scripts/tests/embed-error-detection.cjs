// Exercise the actual injected detector without requiring WebKit or a live YouTube block.
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const swift = fs.readFileSync('SmartTubeIOS/Sources/SmartTubeIOS/Views/Player/TOSPlayerViewModel.swift', 'utf8');
const script = swift.slice(swift.indexOf('            var _errorReported = false;'), swift.indexOf('            function pollVideo()')).replaceAll('\\\\', '\\');
function harness(text, visible = true) {
  const messages = [];
  const el = {textContent: text, getClientRects: () => visible ? [{}] : []};
  let notify;
  const context = {document: {documentElement: {}, querySelectorAll: () => [el]}, postMsg: m => messages.push(m), MutationObserver: class {constructor(cb) {notify = cb;} observe() {}}};
  vm.runInNewContext(script, context);
  return {messages, el, notify: () => notify()};
}
for (const text of ["Sign in to confirm you’re not a bot", 'Sign in', 'Error 153 - Video player configuration error']) {
  const h = harness(text);
  assert.equal(h.messages[0].code, text.startsWith('Error') ? 153 : -2);
  h.notify();
  assert.equal(h.messages.length, 1, 'report only once');
}
const h = harness('');
assert.equal(h.messages.length, 0);
h.el.textContent = "Sign in to confirm you're not a bot";
h.notify();
assert.equal(h.messages[0].code, -2, 'detect text filled in after insertion');
assert.equal(harness('Sign in', false).messages.length, 0, 'ignore hidden overlays');
assert.equal(harness('Loading…').messages.length, 0);
console.log('Embed error detection checks passed');
