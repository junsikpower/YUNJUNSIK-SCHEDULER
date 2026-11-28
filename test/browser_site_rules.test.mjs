import assert from 'node:assert/strict';
import { test } from 'node:test';
import { makeRule } from '../windows/browser_extension/site_rules.mjs';

test('matches the site and its subdomains without matching lookalike hosts', () => {
  const rule = makeRule({host: 'youtube.com', port: null, path: ''}, 1);
  const pattern = new RegExp(rule.condition.regexFilter);
  assert.equal(rule.action.redirect.extensionPath, '/blocked.html');
  assert(pattern.test('https://m.youtube.com/watch?v=123'));
  assert(pattern.test('https://youtube.com./'));
  assert(!pattern.test('https://youtube.com.example.com/'));
  assert(!pattern.test('https://notyoutube.com/'));
  assert(!pattern.test('https://example.com/youtube.com/'));
});

test('matches only the selected path, exact case and effective port', () => {
  const rule = makeRule({host: 'example.com', port: 443, path: '/Webtoon'}, 2);
  const pattern = new RegExp(rule.condition.regexFilter);
  assert(pattern.test('https://example.com/Webtoon/episode'));
  assert(pattern.test('https://example.com/Webtoon?episode=2'));
  assert(pattern.test('http://example.com:443/Webtoon'));
  assert(!pattern.test('https://example.com/Webtoons'));
  assert(!pattern.test('https://example.com/webtoon'));
  assert(!pattern.test('https://example.com:8443/Webtoon'));
});
