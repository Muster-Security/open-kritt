-- Per-scan clone token: a short-lived credential the engine uses to clone the
-- target repository for a single scan. Populated when a scan is created, NULL
-- otherwise. Mirrors the Prisma schema (Scan.cloneToken @map("clone_token")).
-- Without this column a fresh database 500s on GET /api/scans.
ALTER TABLE public.scans
    ADD COLUMN IF NOT EXISTS clone_token text;
