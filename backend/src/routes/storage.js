import { Router } from 'express';

import { readEngineStorage, requestEngineCleanup } from '../lib/engineStorage.js';

const router = Router();

router.get('/', async (_req, res, next) => {
  try {
    res.json(await readEngineStorage());
  } catch (error) {
    next(error);
  }
});

router.post('/cleanup', async (_req, res, next) => {
  try {
    res.status(202).json(await requestEngineCleanup());
  } catch (error) {
    next(error);
  }
});

export default router;
