import assert from 'node:assert/strict';
import { mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

test('storage snapshot and cleanup request use the engine data files', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'kritt-storage-'));
  const snapshot = join(dir, 'engine-storage.json');
  const request = join(dir, 'engine-cleanup.request');
  process.env.OPEN_KRITT_ENGINE_STORAGE_PATH = snapshot;
  process.env.OPEN_KRITT_ENGINE_CLEANUP_REQUEST_PATH = request;
  const { readEngineStorage, requestEngineCleanup } = await import('../src/lib/engineStorage.js');

  assert.equal((await readEngineStorage()).available, false);
  await writeFile(snapshot, JSON.stringify({ alert: true, data: { free_bytes: 1 } }));
  assert.equal((await readEngineStorage()).alert, true);
  await requestEngineCleanup();
  assert.match(await readFile(request, 'utf8'), /T/);
});
