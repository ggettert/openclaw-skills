// Resolve the OpenClaw plugin SDK via createRequire (synchronous, no top-level
// await required by the plugin loader). Tries the canonical specifier first so
// the absolute fallback is only used for local-linked development installs.
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync, renameSync, unlinkSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const _require = createRequire(import.meta.url);

let definePluginEntry;
try {
  ({ definePluginEntry } = _require('openclaw/plugin-sdk/plugin-entry'));
} catch (primaryErr) {
  try {
    ({ definePluginEntry } = _require('/usr/lib/node_modules/openclaw/dist/plugin-sdk/plugin-entry.js'));
  } catch (fallbackErr) {
    throw new Error(
      `bot-delegate-specialists: failed to load plugin SDK.\n` +
      `  Primary: ${primaryErr.message}\n` +
      `  Fallback: ${fallbackErr.message}`
    );
  }
}

function readConfig(cfgPath) {
  return JSON.parse(readFileSync(cfgPath, 'utf8'));
}

function writeConfig(cfgPath, cfg) {
  const tmpPath = `${cfgPath}.tmp`;
  try {
    writeFileSync(tmpPath, JSON.stringify(cfg, null, 2));
    renameSync(tmpPath, cfgPath);
  } catch (err) {
    try { unlinkSync(tmpPath); } catch { /* best-effort cleanup */ }
    throw err;
  }
}

function cfgPath() {
  return join(homedir(), '.openclaw', 'openclaw.json');
}

function getMappings(cfg) {
  return cfg?.plugins?.entries?.['bot-delegate-specialists']?.config?.defaultMappings ?? [];
}

export default definePluginEntry({
  id: 'bot-delegate-specialists',
  name: 'Bot Delegate Specialists',
  description: 'Dispatcher skill that spawns focused subagents to run installed specialty skills instead of doing the work inline.',

  register(api) {
    api.registerCli(
      ({ program }) => {
        const dispatcher = program
          .command('dispatcher')
          .description('Manage bot-delegate-specialists dispatcher config');

        const mappings = dispatcher
          .command('mappings')
          .description('Manage intent → skill mappings');

        // List
        mappings
          .command('list')
          .description('List all configured mappings')
          .action(() => {
            try {
              const configuredMappings = getMappings(readConfig(cfgPath()));
              if (configuredMappings.length === 0) {
                console.log('No custom mappings configured. Plugin defaults are active.');
                return;
              }
              console.log(`\n${configuredMappings.length} mapping(s):\n`);
              configuredMappings.forEach((m, i) => {
                console.log(`  [${i}] intent:  ${m.intent}`);
                console.log(`       skill:   ${m.skill}`);
                console.log(`       model:   ${m.model ?? '(default)'}`);
                if (m.agentId) console.log(`       agentId: ${m.agentId}`);
                console.log();
              });
            } catch (e) {
              console.error('Error reading config:', e.message);
              process.exit(1);
            }
          });

        // Add
        mappings
          .command('add')
          .description('Add a new intent → skill mapping')
          .requiredOption('--intent <intent>', 'Phrase or /regex/i to match in user request')
          .requiredOption('--skill <skill>', 'Installed skill name to invoke')
          .option('--model <model>', 'Model alias: haiku, sonnet, or opus', 'sonnet')
          .option('--agent-id <agentId>', 'Named subagent id (must be in allowedAgentIds)')
          .action((opts) => {
            try {
              const path = cfgPath();
              const cfg = readConfig(path);
              cfg.plugins ??= {};
              cfg.plugins.entries ??= {};
              cfg.plugins.entries['bot-delegate-specialists'] ??= {};
              cfg.plugins.entries['bot-delegate-specialists'].config ??= {};
              cfg.plugins.entries['bot-delegate-specialists'].config.defaultMappings ??= [];

              const entry = { intent: opts.intent, skill: opts.skill, model: opts.model };
              if (opts.agentId) entry.agentId = opts.agentId;

              cfg.plugins.entries['bot-delegate-specialists'].config.defaultMappings.push(entry);
              writeConfig(path, cfg);
              console.log(`Added: "${opts.intent}" → ${opts.skill} (${opts.model})`);
              console.log('Restart the gateway to apply: openclaw gateway restart');
            } catch (e) {
              console.error('Error updating config:', e.message);
              process.exit(1);
            }
          });

        // Remove
        mappings
          .command('remove')
          .description('Remove a mapping by index (see: dispatcher mappings list)')
          .argument('<index>', 'Index of mapping to remove')
          .action((indexStr) => {
            try {
              const index = parseInt(indexStr, 10);
              if (isNaN(index)) { console.error('Index must be a number'); process.exit(1); }
              const path = cfgPath();
              const cfg = readConfig(path);
              const configuredMappings = getMappings(cfg);
              if (index < 0 || index >= configuredMappings.length) {
                console.error(`No mapping at index ${index}. Run 'dispatcher mappings list' to see indexes.`);
                process.exit(1);
              }
              // splice mutates the live array inside cfg — writeConfig
              // then serialises the already-modified object. If getMappings
              // is ever changed to return a copy this will silently no-op.
              const [removed] = configuredMappings.splice(index, 1);
              writeConfig(path, cfg);
              console.log(`Removed [${index}]: "${removed.intent}" → ${removed.skill}`);
              console.log('Restart the gateway to apply: openclaw gateway restart');
            } catch (e) {
              console.error('Error updating config:', e.message);
              process.exit(1);
            }
          });
      },
      {
        descriptors: [
          {
            name: 'dispatcher',
            description: 'Manage bot-delegate-specialists dispatcher config',
            hasSubcommands: true,
          },
        ],
      }
    );
  },
});
