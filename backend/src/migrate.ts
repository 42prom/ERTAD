import { createHash } from 'node:crypto';
import { readdir, readFile } from 'node:fs/promises';
import pg from 'pg';

if (!process.env.MIGRATION_DATABASE_URL) throw new Error('MIGRATION_DATABASE_URL required');
const client = new pg.Client({ connectionString: process.env.MIGRATION_DATABASE_URL });
await client.connect();
try {
  await client.query('SELECT pg_advisory_lock(42420001)');
  await client.query('CREATE SCHEMA IF NOT EXISTS ertad');
  await client.query('CREATE TABLE IF NOT EXISTS ertad.schema_migrations (version text PRIMARY KEY, checksum text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())');
  // Retained ERTAD migrations are reference history, never part of ERTAD's applied schema.
  const dir = new URL('../db/foundation/', import.meta.url);
  for (const version of (await readdir(dir)).filter(file => /^\d{4}_[a-z0-9_]+\.sql$/.test(file)).sort()) {
    const rawSql = await readFile(new URL(version, dir), 'utf8');
    const sqlLf = rawSql.replace(/\r\n/g, '\n');
    const sqlCrlf = sqlLf.replace(/\n/g, '\r\n');
    const checksumLf = createHash('sha256').update(sqlLf).digest('hex');
    const checksumRaw = createHash('sha256').update(rawSql).digest('hex');
    const checksumCrlf = createHash('sha256').update(sqlCrlf).digest('hex');
    const existing = await client.query('SELECT checksum FROM ertad.schema_migrations WHERE version = $1', [version]);
    if (existing.rowCount) {
      const recorded = existing.rows[0].checksum;
      if (recorded !== checksumRaw && recorded !== checksumLf && recorded !== checksumCrlf) {
        throw new Error(`Migration checksum mismatch: ${version}`);
      }
      continue;
    }
    await client.query('BEGIN');
    try {
      await client.query(sqlLf);
      await client.query('INSERT INTO ertad.schema_migrations(version,checksum) VALUES ($1,$2)', [version, checksumLf]);
      await client.query('COMMIT');
      console.log(`Applied ${version}`);
    } catch (error) { await client.query('ROLLBACK'); throw error; }
  }
} finally { await client.end(); }
