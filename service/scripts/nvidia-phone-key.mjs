import { randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const directory = fileURLToPath(new URL('../data/iphone/', import.meta.url));
const path = join(directory, 'nvidia-key-handoff.json');
const keyPattern = /^nvapi-[A-Za-z\d_-]+$/;
const key = readFileSync(0, 'utf8').trim();
if (!keyPattern.test(key)) {
  console.error('Enter an NVIDIA API key beginning with nvapi-.');
  process.exitCode = 1;
} else {
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  const temp = path + '.' + randomUUID();
  try {
    writeFileSync(temp, JSON.stringify({ key }), { mode: 0o600, flag: 'wx' });
    renameSync(temp, path);
    console.log('NVIDIA key staged for the connected iPhone.');
  } finally {
    rmSync(temp, { force: true });
  }
}
