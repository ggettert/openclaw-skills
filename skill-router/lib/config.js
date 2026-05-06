// Config helpers — no SDK dependency so this module is testable in any
// environment, including GitHub Actions runners without OpenClaw installed.
import { readFileSync, writeFileSync, renameSync, unlinkSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export const VALID_MODELS = ['haiku', 'sonnet', 'opus'];

export function cfgPath(homeDir = homedir()) {
  return join(homeDir, '.openclaw', 'openclaw.json');
}

export function readConfig(filePath) {
  try {
    return JSON.parse(readFileSync(filePath, 'utf8'));
  } catch (e) {
    if (e.code === 'ENOENT') {
      throw new Error(`OpenClaw config not found at ${filePath}. Is the gateway running?`);
    }
    throw e;
  }
}

export function writeConfig(filePath, cfg) {
  const tmpPath = `${filePath}.tmp`;
  try {
    writeFileSync(tmpPath, JSON.stringify(cfg, null, 2));
    renameSync(tmpPath, filePath);
  } catch (err) {
    try { unlinkSync(tmpPath); } catch { /* best-effort cleanup */ }
    throw err;
  }
}

export function getMappings(cfg) {
  // Returns a shallow copy so callers can't accidentally mutate stored config.
  return [...(cfg?.plugins?.entries?.['skill-router']?.config?.defaultMappings ?? [])];
}

export function setMappings(cfg, mappings) {
  cfg.plugins ??= {};
  cfg.plugins.entries ??= {};
  cfg.plugins.entries['skill-router'] ??= {};
  cfg.plugins.entries['skill-router'].config ??= {};
  cfg.plugins.entries['skill-router'].config.defaultMappings = mappings;
}
