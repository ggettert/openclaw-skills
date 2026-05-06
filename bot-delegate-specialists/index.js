// Resolve the OpenClaw plugin SDK via createRequire so the import is
// synchronous and compatible with the plugin loader (no top-level await).
// Tries the canonical package name first (works when openclaw is on NODE_PATH),
// then falls back to the global install path for local-linked development.
import { createRequire } from 'node:module';

const _require = createRequire(import.meta.url);

let definePluginEntry;
try {
  ({ definePluginEntry } = _require('openclaw/dist/plugin-sdk/plugin-entry.js'));
} catch {
  ({ definePluginEntry } = _require('/usr/lib/node_modules/openclaw/dist/plugin-sdk/plugin-entry.js'));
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
          .action(async () => {
            const { readFileSync } = await import('node:fs');
            const { homedir } = await import('node:os');
            const { join } = await import('node:path');
            try {
              const cfgPath = join(homedir(), '.openclaw', 'openclaw.json');
              const cfg = JSON.parse(readFileSync(cfgPath, 'utf8'));
              const mappings =
                cfg?.plugins?.entries?.['bot-delegate-specialists']?.config?.defaultMappings;
              if (!mappings || mappings.length === 0) {
                console.log('No custom mappings configured. Plugin defaults are active.');
                return;
              }
              console.log(`\n${mappings.length} mapping(s):\n`);
              mappings.forEach((m, i) => {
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
          .action(async (opts) => {
            const { readFileSync, writeFileSync } = await import('node:fs');
            const { homedir } = await import('node:os');
            const { join } = await import('node:path');
            try {
              const cfgPath = join(homedir(), '.openclaw', 'openclaw.json');
              const cfg = JSON.parse(readFileSync(cfgPath, 'utf8'));
              cfg.plugins ??= {};
              cfg.plugins.entries ??= {};
              cfg.plugins.entries['bot-delegate-specialists'] ??= {};
              cfg.plugins.entries['bot-delegate-specialists'].config ??= {};
              cfg.plugins.entries['bot-delegate-specialists'].config.defaultMappings ??= [];

              const entry = { intent: opts.intent, skill: opts.skill, model: opts.model };
              if (opts.agentId) entry.agentId = opts.agentId;

              cfg.plugins.entries['bot-delegate-specialists'].config.defaultMappings.push(entry);
              writeFileSync(cfgPath, JSON.stringify(cfg, null, 2));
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
          .action(async (indexStr) => {
            const { readFileSync, writeFileSync } = await import('node:fs');
            const { homedir } = await import('node:os');
            const { join } = await import('node:path');
            try {
              const index = parseInt(indexStr, 10);
              if (isNaN(index)) { console.error('Index must be a number'); process.exit(1); }
              const cfgPath = join(homedir(), '.openclaw', 'openclaw.json');
              const cfg = JSON.parse(readFileSync(cfgPath, 'utf8'));
              const mappings =
                cfg?.plugins?.entries?.['bot-delegate-specialists']?.config?.defaultMappings;
              if (!mappings || index < 0 || index >= mappings.length) {
                console.error(`No mapping at index ${index}. Run 'dispatcher mappings list' to see indexes.`);
                process.exit(1);
              }
              const [removed] = mappings.splice(index, 1);
              writeFileSync(cfgPath, JSON.stringify(cfg, null, 2));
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
