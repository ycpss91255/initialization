// Windows only: runs ccstatusline inside this one Node process. It replaces
// run-ccstatusline.sh, which started bash inside bash plus sed on every refresh
// and could keep a broken Git Bash from recovering (git-for-windows/git#6368).
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// ccstatusline prints NBSP instead of spaces. Same rules as the sed script.
const shorten = (text) => text
  .replace(/(\d+)\.\d+%/g, '$1%')
  .replace(/(\d+d)(?:\u00a0[0-9a-z.]+)+/g, '$1')
  .replace(/(\d+hr)(?:\u00a0[0-9a-z.]+)+/g, '$1')
  .replace(/(\d+[a-z])\.\.\./g, '$1')
  .replace(/(\d+)hr/g, '$1h');

const write = process.stdout.write.bind(process.stdout);
process.stdout.write = (chunk, ...rest) =>
  write(typeof chunk === 'string' ? shorten(chunk) : chunk, ...rest);

const entry = join(process.env.APPDATA, 'npm', 'node_modules', 'ccstatusline', 'dist', 'ccstatusline.js');
process.argv[1] = entry;
await import(pathToFileURL(entry).href);
