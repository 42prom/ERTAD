import { createProviderControl } from './modules/security/providerPolicy.js';
import pg from 'pg';
import { createClient } from 'redis';
import pino from 'pino';
import { createApp } from './app.js';
import { readConfig } from './config.js';
import {
  BASE_REQUIRED_MIGRATIONS,
  FULL_REQUIRED_MIGRATIONS,
} from './db/requiredMigrations.js';
import { createNetworkControl } from './modules/security/networkControl.js';
import { setRateLimitRedisClient } from './modules/security/redisRateLimitStore.js';
import { createCachedPolicyReader } from './modules/security/securityLimits.js';
import { startSecurityMailWorker } from './modules/identity/mailDelivery.js';
import { startNotificationDispatcher } from './services/notificationDispatcher.js';
import {
  attachRealtimeRedis,
  closeAllRealtimeStreams,
  REALTIME_REDIS_CHANNEL,
} from './modules/communication/realtime.js';

const config = readConfig();
const logger = pino({ level: 'info' });
const pool = new pg.Pool({ connectionString: config.databaseUrl, max: 10, connectionTimeoutMillis: 1500, query_timeout: 1500, statement_timeout: 1500 });
pool.on('error', () => logger.error({ dependency: 'postgres' }, 'dependency unavailable'));
const redis = createClient({ url: config.redisUrl, disableOfflineQueue: true, socket: { connectTimeout: 1500, reconnectStrategy: retries => Math.min(retries * 200, 3000) } });
redis.on('error', () => logger.warn({ dependency: 'redis' }, 'dependency unavailable'));
setRateLimitRedisClient(redis);
void redis.connect().catch(() => logger.error({ dependency: 'redis' }, 'connection failed'));

const localAdmin = config.enableAdminApi
  ? (await import('./localAdmin.js')).createAdminApiRouter(config.webOrigin, {
      requireMfa: config.mode === 'production',
      enableLocalDemo: config.mode !== 'production' && process.env.ERTAD_LOCAL_ADMIN === 'true',
    })
  : undefined;
const localMobile = config.enableMobileApi
  ? (await import('./modules/mobile/router.js')).createMobileApiRouter(config.webOrigin, {
      enableDevBridge: config.mode !== 'production' && process.env.ERTAD_LOCAL_ADMIN === 'true',
    })
  : undefined;

const realtimeSubscriber = localAdmin || localMobile ? redis.duplicate() : undefined;
if (realtimeSubscriber) {
  realtimeSubscriber.on('error', () => logger.warn({ dependency: 'redis-pubsub' }, 'dependency unavailable'));
  const onRealtimeMessage = attachRealtimeRedis((message) => {
    if (redis.isReady) void redis.publish(REALTIME_REDIS_CHANNEL, message).catch(() => {});
  });
  void realtimeSubscriber
    .connect()
    .then(() => realtimeSubscriber.subscribe(REALTIME_REDIS_CHANNEL, (message) => onRealtimeMessage(message)))
    .catch(() => logger.warn({ dependency: 'redis-pubsub' }, 'pubsub subscription deferred'));
}

if (config.mode === 'production' || process.env.ENFORCE_RESTRICTED_DB_ROLE === 'true') {
  const { assertRestrictedDatabaseRole } = await import('./db/client.js');
  await assertRestrictedDatabaseRole();
}
const readNetworkPolicy = createCachedPolicyReader(
  async () => (await pool.query('SELECT ertad.current_network_policy() policy')).rows[0].policy,
  10_000
);
const readSecurityLimits = createCachedPolicyReader(
  async () => (await pool.query('SELECT ertad.current_security_limits() policy')).rows[0].policy,
  10_000
);
const readProviderPolicy = createCachedPolicyReader(
  async () => (await pool.query('SELECT ertad.current_provider_policy() policy')).rows[0].policy,
  10_000
);
const network = process.env.ERTAD_NETWORK_CONTROL === 'true' ? createNetworkControl(
  process.env.ERTAD_PROXY_SECRET!, process.env.ERTAD_NETWORK_IP_KEY!,
  readNetworkPolicy,
  process.env.ERTAD_COUNTRY_HEADERS_VERIFIED === 'true',
) : undefined;
const app = createApp({
  postgres: async () => {
    const required = config.enableAdminApi ? FULL_REQUIRED_MIGRATIONS : BASE_REQUIRED_MIGRATIONS;
    const result = await pool.query('SELECT version FROM ertad.schema_migrations WHERE version = ANY($1::text[])', [required]);
    if (result.rowCount !== required.length) throw new Error('Schema not ready');
  },
  redis: async () => { if (await redis.ping() !== 'PONG') throw new Error('Redis unavailable'); },
  storage: async () => {
    const result = await fetch(config.storageHealthUrl, { signal: AbortSignal.timeout(1500) });
    if (!result.ok) throw new Error('Storage unavailable');
  },
}, logger, config.webOrigin, localAdmin, network, localAdmin ? readSecurityLimits : undefined, localAdmin ? createProviderControl(readProviderPolicy) : undefined, localMobile, config.trustProxy);
const server = app.listen(config.port, config.host, (error?: Error) => {
  if (error) { logger.error('API could not bind configured address'); process.exit(1); }
  logger.info({ port: config.port }, 'ERTAD foundation listening');
});
const stopMail = config.runEmbeddedWorkers
  ? startSecurityMailWorker(() => logger.warn('Security mail processing unavailable'))
  : async () => {};
const stopDispatcher = config.runEmbeddedWorkers
  ? startNotificationDispatcher(15_000)
  : async () => {};
if (config.enableAdminApi && !config.runEmbeddedWorkers) {
  logger.info('Embedded workers disabled on API host; expect standalone worker process');
}
let stopping = false;
const shutdown = () => {
  if (stopping) return;
  stopping = true;
  const deadline = setTimeout(() => process.exit(1), 10_000).unref();
  closeAllRealtimeStreams();
  server.closeIdleConnections?.();
  server.close(() => {
    void Promise.allSettled([
      pool.end(),
      stopDispatcher(),
      ...(localAdmin || localMobile
        ? [stopMail().then(() => import('./db/client.js')).then(database => database.close())]
        : []),
      Promise.resolve().then(() => { if (redis.isOpen) redis.destroy(); }),
      Promise.resolve().then(() => { if (realtimeSubscriber?.isOpen) realtimeSubscriber.destroy(); }),
    ])
      .then(() => { clearTimeout(deadline); process.exit(0); });
  });
  server.closeAllConnections?.();
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
