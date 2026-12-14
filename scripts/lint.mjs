import { readdir } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
async function check(directory) {
  for (const file of await readdir(directory, { withFileTypes: true })) {
    if (file.isDirectory()) { await check(`${directory}/${file.name}`); continue; }
    if (!file.name.endsWith('.mjs')) continue;
    const result = spawnSync(process.execPath, ['--check', `${directory}/${file.name}`], { stdio: 'inherit' });
    if (result.status !== 0) process.exit(result.status ?? 1);
  }
}

for (const directory of ['scripts', 'examples', 'tests', 'cli']) await check(directory);
