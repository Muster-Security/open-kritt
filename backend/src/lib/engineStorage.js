import { readFile, writeFile } from 'node:fs/promises';

const SNAPSHOT_PATH =
  process.env.OPEN_KRITT_ENGINE_STORAGE_PATH || '/engine-data/engine-storage.json';
const CLEANUP_REQUEST_PATH =
  process.env.OPEN_KRITT_ENGINE_CLEANUP_REQUEST_PATH || '/engine-data/engine-cleanup.request';

export async function readEngineStorage() {
  try {
    const raw = await readFile(SNAPSHOT_PATH, 'utf8');
    return JSON.parse(raw);
  } catch (error) {
    if (error && error.code === 'ENOENT') {
      return { available: false, alert: false, error: 'storage snapshot missing' };
    }
    throw error;
  }
}

export async function requestEngineCleanup() {
  await writeFile(CLEANUP_REQUEST_PATH, `${new Date().toISOString()}\n`, 'utf8');
  return { requested: true };
}
