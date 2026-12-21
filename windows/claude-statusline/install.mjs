// Windows only: installs the Claude Code status line. Run: node install.mjs
// Only the statusLine key of ~/.claude/settings.json changes.
import { copyFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

if (process.platform !== 'win32') throw new Error('Windows only. On Ubuntu use the claude-code-config module.');

const here = dirname(fileURLToPath(import.meta.url));
const entry = join(process.env.APPDATA, 'npm', 'node_modules', 'ccstatusline', 'dist', 'ccstatusline.js');
if (!existsSync(entry)) throw new Error('ccstatusline not found. Run first: npm install -g ccstatusline');

// Read the settings before writing anything, so invalid JSON changes nothing.
const claude = join(homedir(), '.claude');
const settingsPath = join(claude, 'settings.json');
const settings = existsSync(settingsPath)
  ? JSON.parse(readFileSync(settingsPath, 'utf8').replace(/^\ufeff/, ''))
  : {};

mkdirSync(claude, { recursive: true });
const script = join(claude, 'statusline-windows.mjs');
copyFileSync(join(here, 'statusline-windows.mjs'), script);

// Claude Code runs this through Git Bash, which needs forward slashes. There is
// no refreshInterval on purpose: a timer keeps starting Git Bash processes.
settings.statusLine = { type: 'command', command: `node "${script.replaceAll('\\', '/')}"` };
writeFileSync(`${settingsPath}.tmp`, `${JSON.stringify(settings, null, 2)}\n`);
renameSync(`${settingsPath}.tmp`, settingsPath);

// Keep an existing widget layout; it may hold local changes.
const layout = join(homedir(), '.config', 'ccstatusline', 'settings.json');
if (!existsSync(layout)) {
  mkdirSync(dirname(layout), { recursive: true });
  copyFileSync(join(here, '..', '..', 'module', 'config', 'claude', 'ccstatusline.settings.json'), layout);
}
console.log(`Installed ${script}`);
