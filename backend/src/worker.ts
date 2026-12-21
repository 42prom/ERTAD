import pino from 'pino';
import { readConfig } from './config.js';
import { assertRestrictedDatabaseRole, close as closeDatabase } from './db/client.js';
import { startSecurityMailWorker } from './modules/identity/mailDelivery.js';
import { startNotificationDispatcher } from './services/notificationDispatcher.js';

const logger = pino({ level: process.env.LOG_LEVEL ?? 'info' });
const config = readConfig();

if (!config.enableAdminApi) {
  logger.info('Worker mode idle: background dispatch disabled by configuration');
  process.exit(0);
}

if (config.mode === 'production' || process.env.ENFORCE_RESTRICTED_DB_ROLE === 'true') {
  await assertRestrictedDatabaseRole();
}

const rawInterval = Number.parseInt(process.env.ERTAD_WORKER_INTERVAL_MS ?? '15000', 10);
const intervalMs = Number.isInteger(rawInterval)
  ? Math.max(5_000, Math.min(60_000, rawInterval))
  : 15_000;

const stopMail = startSecurityMailWorker(
  () => logger.warn({ worker: 'security-mail' }, 'Security mail batch failed'),
  { unref: false }
);
const stopDispatcher = startNotificationDispatcher(intervalMs, { unref: false });

logger.info({ mode: config.mode, intervalMs }, 'ERTAD background workers started');

let stopping = false;
const shutdown = () => {
  if (stopping) return;
  stopping = true;
  const deadline = setTimeout(() => {
    logger.error('Worker shutdown timed out');
    process.exit(1);
  }, 15_000).unref();

  void Promise.allSettled([stopMail(), stopDispatcher()])
    .then(() => closeDatabase())
    .finally(() => {
      clearTimeout(deadline);
      logger.info('ERTAD background workers stopped');
      process.exit(0);
    });
};

process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
