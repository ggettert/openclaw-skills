// Tests for config helper functions in lib/config.js.
// No OpenClaw SDK dependency — runs on any Node >=22 environment including CI.
// Run with: node --test test/config.test.js
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync, unlinkSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';

import {
  cfgPath,
  readConfig,
  writeConfig,
  getMappings,
  setMappings,
} from '../lib/config.js';

// --- cfgPath ---

test('cfgPath: uses homedir by default', () => {
  const p = cfgPath();
  assert.ok(p.endsWith('.openclaw/openclaw.json'), `unexpected: ${p}`);
});

test('cfgPath: accepts injectable homeDir', () => {
  assert.equal(cfgPath('/tmp/fake'), '/tmp/fake/.openclaw/openclaw.json');
});

// --- readConfig ---

test('readConfig: parses valid JSON', () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  writeFileSync(p, JSON.stringify({ foo: 'bar' }));
  try {
    assert.deepEqual(readConfig(p), { foo: 'bar' });
  } finally {
    unlinkSync(p);
  }
});

test('readConfig: throws friendly error on ENOENT', () => {
  assert.throws(
    () => readConfig('/nonexistent/path/openclaw.json'),
    (err) => err.message.includes('not found') && err.message.includes('gateway'),
  );
});

test('readConfig: throws on invalid JSON', () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  writeFileSync(p, 'not json');
  try {
    assert.throws(() => readConfig(p), SyntaxError);
  } finally {
    unlinkSync(p);
  }
});

// --- writeConfig ---

test('writeConfig: writes and reads back correctly', () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  const cfg = { plugins: { entries: { 'skill-router': { config: { defaultMappings: [] } } } } };
  try {
    writeConfig(p, cfg);
    assert.deepEqual(readConfig(p), cfg);
  } finally {
    try { unlinkSync(p); } catch { /* ok */ }
  }
});

test('writeConfig: no .tmp file left on success', () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  writeConfig(p, { ok: true });
  try {
    assert.throws(() => readConfig(p + '.tmp'), (e) => e.message.includes('not found'));
  } finally {
    try { unlinkSync(p); } catch { /* ok */ }
  }
});

// --- getMappings ---

test('getMappings: returns [] for empty config', () => {
  assert.deepEqual(getMappings({}), []);
});

test('getMappings: returns [] when mappings missing', () => {
  const cfg = { plugins: { entries: { 'skill-router': { config: {} } } } };
  assert.deepEqual(getMappings(cfg), []);
});

test('getMappings: returns configured mappings', () => {
  const mappings = [{ intent: '/test/i', skill: 'my-skill', model: 'sonnet' }];
  const cfg = { plugins: { entries: { 'skill-router': { config: { defaultMappings: mappings } } } } };
  assert.deepEqual(getMappings(cfg), mappings);
});

test('getMappings: returns a copy — mutating result does not affect stored config', () => {
  const cfg = { plugins: { entries: { 'skill-router': { config: { defaultMappings: [
    { intent: 'a', skill: 'sa', model: 'sonnet' },
  ] } } } } };
  // Mutate the returned array
  getMappings(cfg).splice(0, 1);
  // Stored value must be unaffected
  assert.equal(getMappings(cfg).length, 1, 'getMappings should return a copy, not a live ref');
});

// --- setMappings ---

test('setMappings: creates nested path if missing', () => {
  const cfg = {};
  const mappings = [{ intent: 'foo', skill: 'bar', model: 'sonnet' }];
  setMappings(cfg, mappings);
  assert.deepEqual(cfg.plugins.entries['skill-router'].config.defaultMappings, mappings);
});

test('setMappings: overwrites existing mappings', () => {
  const cfg = {};
  setMappings(cfg, [{ intent: 'a', skill: 'sa', model: 'sonnet' }]);
  setMappings(cfg, [{ intent: 'b', skill: 'sb', model: 'opus' }]);
  assert.equal(getMappings(cfg).length, 1);
  assert.equal(getMappings(cfg)[0].intent, 'b');
});

// --- remove pattern (copy, splice, setMappings) ---

test('remove: copy+splice+setMappings writes correct state', () => {
  const cfg = {};
  setMappings(cfg, [
    { intent: 'a', skill: 'sa', model: 'sonnet' },
    { intent: 'b', skill: 'sb', model: 'sonnet' },
  ]);
  const updated = [...getMappings(cfg)];
  updated.splice(0, 1);
  setMappings(cfg, updated);
  assert.equal(getMappings(cfg).length, 1);
  assert.equal(getMappings(cfg)[0].intent, 'b');
});

test('remove: original input array is unaffected', () => {
  const cfg = {};
  const original = [
    { intent: 'x', skill: 'sx', model: 'sonnet' },
    { intent: 'y', skill: 'sy', model: 'sonnet' },
  ];
  setMappings(cfg, [...original]);
  const updated = [...getMappings(cfg)];
  updated.splice(1, 1);
  setMappings(cfg, updated);
  assert.equal(original.length, 2, 'original array must be unaffected');
  assert.equal(original[1].intent, 'y');
});

// --- add pattern ---

test('add: appending to existing mappings preserves prior entries', () => {
  const cfg = {};
  setMappings(cfg, [{ intent: 'a', skill: 'sa', model: 'sonnet' }]);
  const existing = getMappings(cfg);
  setMappings(cfg, [...existing, { intent: 'b', skill: 'sb', model: 'opus' }]);
  assert.equal(getMappings(cfg).length, 2);
  assert.equal(getMappings(cfg)[0].intent, 'a');
  assert.equal(getMappings(cfg)[1].intent, 'b');
});
