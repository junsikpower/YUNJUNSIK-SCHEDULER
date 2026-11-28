const test = require('node:test');
const assert = require('node:assert/strict');
const {shouldNotify, validTokens} = require('../sync-policy');
test('notifies committed schedule changes', () => {
  assert.equal(shouldNotify({revision:1}, {revision:2,alarmSchema:2}), true);
  assert.equal(shouldNotify(null, {revision:1,alarmSchema:2}), true);
});
test('ignores metadata only writes and incompatible payloads', () => {
  assert.equal(shouldNotify({revision:2,text:'a'}, {revision:2,text:'a',alarmSchema:2}), false);
  assert.equal(shouldNotify({}, null), false);
  assert.equal(shouldNotify({}, {text:'old app'}), false);
});
test('filters and deduplicates device registrations', () => {
  const token = 'a'.repeat(50);
  assert.deepEqual(validTokens([{token,platform:'android'},{token,platform:'android'},{token:'bad',platform:'android'},{token,platform:'windows'}]), [token]);
});
