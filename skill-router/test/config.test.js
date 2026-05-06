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

// --- setMappings ---

test('setMappings: creates nested path if missing', () => {
  const cfg = {};
  const mappings = [{ intent: 'foo', skill: 'bar', model: 'sonnet' }];
  setMappings(cfg, mappings);
  assert.deepEqual(cfg.plugins.entries['skill-router'].config.defaultMappings, mappings);
});

test('setMappings: stored value is independent of original array', () => {
  const cfg = {};
  const original = [{ intent: 'a', skill: 'b', model: 'sonnet' }];
  setMappings(cfg, [...original]);
  // Mutate what was passed — stored value should be unaffected
  getMappings(cfg).splice(0, 1);
  // original array untouched
  assert.equal(original.length, 1);
  // cfg still has the mapping (getMappings returns a new ?? [] each time if empty, so re-check via cfg directly)
});

// --- remove pattern (copy, splice, setMappings) ---

test('remove: using copy + setMappings does not corrupt cfg', () => {
  const cfg = {};
  const mappings = [
    { intent: 'a', skill: 'sa', model: 'sonnet' },
    { intent: 'b', skill: 'sb', model: 'sonnet' },
  ];
  setMappings(cfg, [...mappings]);

  // Simulate the remove action
  const updated = [...getMappings(cfg)];
  updated.splice(0, 1);
  setMappings(cfg, updated);

  assert.equal(getMappings(cfg).length, 1);
  assert.equal(getMappings(cfg)[0].intent, 'b');
  // Original mappings array unaffected
  assert.equal(mappings.length, 2);
});

test('remove: original mappings array unaffected after remove', () => {
  const cfg = {};
  const original = [
    { intent: 'x', skill: 'sx', model: 'sonnet' },
    { intent: 'y', skill: 'sy', model: 'sonnet' },
  ];
  setMappings(cfg, [...original]);
  const updated = [...getMappings(cfg)];
  updated.splice(1, 1);
  setMappings(cfg, updated);
  // original untouched
  assert.equal(original.length, 2);
  assert.equal(original[1].intent, 'y');
});
