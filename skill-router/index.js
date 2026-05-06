// Resolve the OpenClaw plugin SDK via createRequire (synchronous, no top-level
// await required by the plugin loader). Tries the canonical specifier first so
// the absolute fallback is only used for local-linked development installs.
import { createRequire } from 'node:module';
import { cfgPath, readConfig, writeConfig, getMappings, setMappings, VALID_MODELS } from './lib/config.js';

const _require = createRequire(import.meta.url);

let definePluginEntry;
try {
  ({ definePluginEntry } = _require('openclaw/plugin-sdk/plugin-entry'));
} catch (primaryErr) {
  try {
    ({ definePluginEntry } = _require('/usr/lib/node_modules/openclaw/dist/plugin-sdk/plugin-entry.js'));
  } catch (fallbackErr) {
    throw new Error(
      `skill-router: failed to load plugin SDK.\n` +
      `  Primary: ${primaryErr.message}\n` +
      `  Fallback: ${fallbackErr.message}`
    );
  }
}



export default definePluginEntry({
  id: 'skill-router',
  name: 'Skill Router',
  description: 'Routing infrastructure for your OpenClaw skill ecosystem. Configure intent → skill mappings so your bot automatically dispatches depth-heavy work to the right specialist.',

  register(api) {
    api.registerCli(
      ({ program }) => {
        const router = program
          .command('router')
          .description('Manage skill-router mappings config');

        const mappings = router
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
          .option('--model <model>', `Model alias (${VALID_MODELS.join('|')})`, 'sonnet')
          .option('--agent-id <agentId>', 'Named subagent id (must be in allowedAgentIds)')
          .action((opts) => {
            if (!VALID_MODELS.includes(opts.model)) {
              console.error(`Invalid model: "${opts.model}". Must be one of: ${VALID_MODELS.join(', ')}`);
              process.exit(1);
            }
            try {
              const path = cfgPath();
              const cfg = readConfig(path);
              const existing = getMappings(cfg);
              const entry = { intent: opts.intent, skill: opts.skill, model: opts.model };
              if (opts.agentId) entry.agentId = opts.agentId;
              setMappings(cfg, [...existing, entry]);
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
          .description('Remove a mapping by index (see: router mappings list)')
          .argument('<index>', 'Index of mapping to remove')
          .action((indexStr) => {
            try {
              const index = parseInt(indexStr, 10);
              if (isNaN(index)) { console.error('Index must be a number'); process.exit(1); }
              const path = cfgPath();
              const cfg = readConfig(path);
              const configuredMappings = getMappings(cfg);
              if (index < 0 || index >= configuredMappings.length) {
                console.error(`No mapping at index ${index}. Run 'router mappings list' to see indexes.`);
                process.exit(1);
              }
              const updated = [...configuredMappings];
              const [removed] = updated.splice(index, 1);
              setMappings(cfg, updated);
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
            name: 'router',
            description: 'Manage skill-router mappings config',
            hasSubcommands: true,
          },
        ],
      }
    );
  },
});
