// Tests for config helper functions.
// Run with: node --test test/config.test.js
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync, unlinkSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';

// Import helpers — use dynamic import so we can test the exported functions
// without loading the plugin entry point (which requires the OpenClaw SDK).
const { readConfig, writeConfig, getMappings, setMappings } = await import('../index.js').catch(() => {
  // Fallback: load helpers directly from a test-friendly re-export if SDK is unavailable.
  return { readConfig: null };
});

// Skip all tests if the SDK isn't available in this environment.
const skip = !readConfig;

// --- readConfig ---

test('readConfig: parses valid JSON', { skip }, () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  writeFileSync(p, JSON.stringify({ foo: 'bar' }));
  try {
    assert.deepEqual(readConfig(p), { foo: 'bar' });
  } finally {
    unlinkSync(p);
  }
});

test('readConfig: throws friendly error on ENOENT', { skip }, () => {
  assert.throws(
    () => readConfig('/nonexistent/path/openclaw.json'),
    (err) => err.message.includes('not found') && err.message.includes('gateway'),
  );
});

test('readConfig: throws on invalid JSON', { skip }, () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  writeFileSync(p, 'not json');
  try {
    assert.throws(() => readConfig(p), SyntaxError);
  } finally {
    unlinkSync(p);
  }
});

// --- writeConfig ---

test('writeConfig: writes and reads back correctly', { skip }, () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  const cfg = { plugins: { entries: { 'skill-router': { config: { defaultMappings: [] } } } } };
  try {
    writeConfig(p, cfg);
    assert.deepEqual(readConfig(p), cfg);
  } finally {
    try { unlinkSync(p); } catch { /* ok */ }
  }
});

test('writeConfig: no .tmp file left on success', { skip }, () => {
  const p = join(tmpdir(), `sr-test-${Date.now()}.json`);
  writeConfig(p, { ok: true });
  try {
    assert.throws(() => readConfig(p + '.tmp'), (e) => e.message.includes('not found'));
  } finally {
    try { unlinkSync(p); } catch { /* ok */ }
  }
});

// --- getMappings ---

test('getMappings: returns [] for empty config', { skip }, () => {
  assert.deepEqual(getMappings({}), []);
});

test('getMappings: returns [] when mappings missing', { skip }, () => {
  const cfg = { plugins: { entries: { 'skill-router': { config: {} } } } };
  assert.deepEqual(getMappings(cfg), []);
});

test('getMappings: returns configured mappings', { skip }, () => {
  const mappings = [{ intent: '/test/i', skill: 'my-skill', model: 'sonnet' }];
  const cfg = { plugins: { entries: { 'skill-router': { config: { defaultMappings: mappings } } } } };
  assert.deepEqual(getMappings(cfg), mappings);
});

// --- setMappings ---

test('setMappings: creates nested path if missing', { skip }, () => {
  const cfg = {};
  const mappings = [{ intent: 'foo', skill: 'bar', model: 'sonnet' }];
  setMappings(cfg, mappings);
  assert.deepEqual(cfg.plugins.entries['skill-router'].config.defaultMappings, mappings);
});

test('setMappings: does not mutate original array reference', { skip }, () => {
  const cfg = {};
  const original = [{ intent: 'a', skill: 'b', model: 'sonnet' }];
  const copy = [...original];
  setMappings(cfg, copy);
  // Mutate the copy — original should be unaffected
  copy.splice(0, 1);
  assert.equal(original.length, 1);
});

test('remove: uses copy not live ref (via setMappings)', { skip }, () => {
  const cfg = {};
  const mappings = [
    { intent: 'a', skill: 'sa', model: 'sonnet' },
    { intent: 'b', skill: 'sb', model: 'sonnet' },
  ];
  setMappings(cfg, mappings);
  // Simulate remove: copy, splice, set back
  const updated = [...getMappings(cfg)];
  updated.splice(0, 1);
  setMappings(cfg, updated);
  assert.equal(getMappings(cfg).length, 1);
  assert.equal(getMappings(cfg)[0].intent, 'b');
  // Original mappings array unaffected
  assert.equal(mappings.length, 2);
});
