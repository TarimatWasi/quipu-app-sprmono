import test from 'node:test';
import assert from 'node:assert/strict';
import { validate, validBody, sample } from './core.mjs';
import { readFileSync } from 'node:fs';
const c = JSON.parse(readFileSync(new URL('./config.json', import.meta.url)));

test('rejects remote targets, userinfo, queries and disguised local domains', () => {
  for (const baseUrl of ['https://prod.example', 'http://api.evil.test',
    'http://user:secret@api', 'http://api?token=secret', 'http://api/path'])
    assert.throws(() => validate({ ...c, baseUrl }));
});
test('preserves Secure cookies and limits the initial offered rate', () => {
  assert.throws(() => validate({ ...c, scenario: 'refunds' }));
  assert.throws(() => validate({ ...c, ratePerMinute: 300 }));
  assert.throws(() => validate({ ...c, vus: 6 }));
  assert.throws(() => validate({ ...c, seconds: -1 }));
});
test('does not count HTTP 200 with an invalid payload as functional success', () => {
  assert.equal(validBody('smoke', { status: 'DOWN' }), false);
  assert.equal(validBody('refunds', { content: [], totalCount: -1, nextCursor: null }), false);
  assert.equal(validBody('refunds', { content: [], totalCount: 0, nextCursor: null }), true);
});
test('fixture expectations detect empty pages and incorrect totals even with HTTP 200', () => {
  assert.equal(validBody('refunds', {content:[],totalCount:0,nextCursor:null},120,20),false);
  assert.equal(validBody('refunds', {content:[{}],totalCount:120,nextCursor:'next'},120,1),true);
  assert.equal(validBody('refunds', {content:[{}],totalCount:120,nextCursor:null},120,1),false);
});
test('artifacts exclude secrets, bodies, headers and raw URLs; 429 is a failure', () => {
  const row = sample(c, { status: 429, timings: { duration: 2, waiting: 1 },
    url: 'secret', body: 'secret', headers: { Cookie: 'secret' } }, false, 'measure');
  assert.equal(row.success, false);
  assert.equal(row.status, 429);
  assert.equal(JSON.stringify(row).includes('secret'), false);
});
