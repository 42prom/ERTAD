import { Pool, PoolClient } from 'pg';
import { getDatabaseUrl } from '../config/secrets';

const pool = new Pool({
  connectionString: getDatabaseUrl(),
  options: '-c search_path=ertad,public -c jit=off',
  max: Math.max(10, Math.min(100, Number(process.env.ERTAD_DB_POOL_MAX ?? 40) || 40)),
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 5000,
  statement_timeout: 10000, // 10 seconds max query time
});

// Handle pool errors without terminating the API process on transient idle disconnects (e.g. 57P01).
// pg.Pool automatically evicts the errored idle client and opens a fresh connection on next checkout.
pool.on('error', (err) => {
  console.error('Unexpected error on idle client', databaseErrorMetadata(err));
});

export interface QueryResult<T = any> {
  rows: T[];
  rowCount: number | null;
}

function databaseErrorMetadata(error: unknown): Record<string, unknown> {
  if (!error || typeof error !== 'object') {
    return { message: 'Unknown database error' };
  }
  const dbError = error as Record<string, unknown>;
  return {
    message: typeof dbError.message === 'string' ? dbError.message : 'Database operation failed',
    code: dbError.code,
    constraint: dbError.constraint,
    table: dbError.table,
    severity: dbError.severity,
  };
}

/**
 * Execute a query with the connection pool
 */
export async function query<T = any>(text: string, params?: any[]): Promise<QueryResult<T>> {
  const start = Date.now();
  try {
    const res = await pool.query(text, params);
    const duration = Date.now() - start;

    if (process.env.ERTAD_LOG_QUERIES === 'true') {
      console.log('Executed query', { text, duration, rows: res.rowCount });
    }

    return res;
  } catch (error) {
    // Never log PostgreSQL `detail`: uniqueness errors can include sensitive identifiers,
    // identifiers, or other values from bound parameters.
    console.error('Database query error', { text, error: databaseErrorMetadata(error) });
    throw error;
  }
}

/**
 * Get a client from the pool for transactions
 */
export async function getClient(): Promise<PoolClient> {
  const client = await pool.connect();
  return client;
}

const CONNECTION_ERROR_CODES = new Set(['57P01', '57P02', '57P03', '08006', '08003', '08000']);

function isConnectionError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const e = error as { code?: unknown; message?: unknown };
  if (typeof e.code === 'string' && CONNECTION_ERROR_CODES.has(e.code)) return true;
  if (typeof e.message === 'string' && /Connection terminated|ECONNRESET/i.test(e.message)) {
    return true;
  }
  return false;
}

/**
 * Execute a transaction
 */
export async function transaction<T>(callback: (client: PoolClient) => Promise<T>): Promise<T> {
  const client = await getClient();
  let releaseError: Error | undefined;

  try {
    await client.query('BEGIN');
    const result = await callback(client);
    await client.query('COMMIT');
    return result;
  } catch (error) {
    if (isConnectionError(error)) {
      releaseError = error instanceof Error ? error : new Error('Database connection lost');
    }
    try {
      await client.query('ROLLBACK');
    } catch (rollbackErr) {
      releaseError = rollbackErr instanceof Error ? rollbackErr : new Error('Rollback failed');
    }
    const operational = Boolean(
      error && typeof error === 'object' && (error as Record<string, unknown>).isOperational
    );
    if (!operational) {
      console.error('Database transaction error:', databaseErrorMetadata(error));
    }
    throw error;
  } finally {
    client.release(releaseError);
  }
}

/** Only for callbacks whose effects are entirely in this database transaction.
 * PostgreSQL aborts a deadlock victim, so rerunning its authorization, writes and
 * audit is safe. Never use for storage/network effects or uncertain commits.
 */
export async function retryDeadlockedTransaction<T>(
  callback: (client: PoolClient) => Promise<T>
): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    try {
      return await transaction(callback);
    } catch (error) {
      if ((error as { code?: string })?.code !== '40P01' || attempt >= 2) throw error;
      const delay = 15 * (attempt + 1) + Math.floor(Math.random() * 15);
      await new Promise((resolve) => setTimeout(resolve, delay));
    }
  }
}

/**
 * Check database connection health
 */
export async function checkHealth(): Promise<boolean> {
  try {
    await query('SELECT 1');
    return true;
  } catch (error) {
    console.error('Database health check failed', error);
    return false;
  }
}

interface DatabaseRoleSecurity {
  role_name: string;
  is_superuser: boolean;
  can_create_role: boolean;
  can_create_db: boolean;
  can_replicate: boolean;
  can_bypass_rls: boolean;
  can_create_public: boolean;
  owns_database: boolean;
  owned_objects: string | number;
}

/** Prove that the web process is not connected as an owner or administrator. */
export async function assertRestrictedDatabaseRole(): Promise<void> {
  const result = await pool.query<DatabaseRoleSecurity>(`
    SELECT current_user AS role_name,
           role.rolsuper AS is_superuser,
           role.rolcreaterole AS can_create_role,
           role.rolcreatedb AS can_create_db,
           role.rolreplication AS can_replicate,
           role.rolbypassrls AS can_bypass_rls,
           has_schema_privilege(current_user, 'public', 'CREATE') AS can_create_public,
           database.datdba = role.oid AS owns_database,
           (SELECT COUNT(*)
              FROM pg_class object
              JOIN pg_namespace namespace ON namespace.oid = object.relnamespace
             WHERE object.relowner = role.oid
               AND namespace.nspname NOT IN ('pg_catalog', 'information_schema')
               AND namespace.nspname NOT LIKE 'pg_toast%') AS owned_objects
      FROM pg_roles role
      JOIN pg_database database ON database.datname = current_database()
     WHERE role.rolname = current_user
  `);
  const role = result.rows[0];
  if (!role) throw new Error('Unable to inspect the PostgreSQL runtime role.');
  const unsafe =
    role.is_superuser ||
    role.can_create_role ||
    role.can_create_db ||
    role.can_replicate ||
    role.can_bypass_rls ||
    role.can_create_public ||
    role.owns_database ||
    Number(role.owned_objects) > 0;
  if (unsafe) {
    throw new Error(
      `PostgreSQL runtime role '${role.role_name}' is privileged or owns schema objects.`
    );
  }
}

/**
 * Close all database connections (for graceful shutdown)
 */
export async function close(): Promise<void> {
  await pool.end();
}

// Export pool both as named and default export
export { pool };
export default pool;
