'use strict';
function shouldNotify(before, after) {
  if (!after || after.alarmSchema !== 2) return false;
  return !before || before.revision !== after.revision || before.payloadHash !== after.payloadHash ||
    before.text !== after.text || JSON.stringify(before.archives) !== JSON.stringify(after.archives);
}
function validTokens(devices) {
  return [...new Set(devices.filter(d => d.platform === 'android' && typeof d.token === 'string' && d.token.length > 20).map(d => d.token))];
}
module.exports = { shouldNotify, validTokens };
