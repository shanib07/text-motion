import { readFile } from 'node:fs/promises';
import { parentPort, workerData } from 'node:worker_threads';
import { buildFormaGlb } from './forma-engine.mjs';

try {
  const wasm = await readFile(new URL('./node_modules/forma-3d/wasm/forma.wasm', import.meta.url));
  const glb = await buildFormaGlb(workerData, wasm);
  parentPort.postMessage({ glb }, [glb.buffer]);
} catch (error) {
  parentPort.postMessage({ error: error.message.slice(0, 450) });
}
