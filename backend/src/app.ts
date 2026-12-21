import type { ProviderControl } from './modules/security/providerPolicy';
import {
  createRedisRateLimitStore,
} from './modules/security/redisRateLimitStore';
import {
  createApiLimits,
  loadSecurityLimits,
  rateLimitKey,
  type SecurityLimitsReader,
} from './modules/security/securityLimits';
import { randomUUID } from 'node:crypto';
import express, { type ErrorRequestHandler, type Router } from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { rateLimit } from 'express-rate-limit';
import type { Logger } from 'pino';
import { SecurityTelemetry } from './modules/security/telemetry';
import type { NetworkControl } from './modules/security/networkControl';

export type DependencyChecks = Record<'postgres' | 'redis' | 'storage', () => Promise<unknown>>;

async function healthy(check: () => Promise<unknown>): Promise<boolean> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    await Promise.race([
      Promise.resolve().then(check),
      new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('timeout')), 2000); }),
    ]);
    return true;
  } catch { return false; }
  finally { clearTimeout(timer); }
}

export function createApp(checks: DependencyChecks, logger: Logger, origin: string, localAdmin?: Router, network?: NetworkControl, limitsReader?: SecurityLimitsReader, providerControl?: ProviderControl, localMobile?: Router, trustProxy: boolean | number = false) {
  const app = express();
  app.locals.dependencyChecks = checks;
  const telemetry = new SecurityTelemetry();
  app.locals.securityTelemetry = telemetry;
  app.locals.networkControl = network;
  app.locals.providerControl = providerControl;
  app.disable('x-powered-by');
  app.set('trust proxy', trustProxy);
  app.use((req, res, next) => {
    const requestId = randomUUID();
    res.locals.requestId = requestId;
    res.setHeader('X-Request-ID', requestId);
    res.setHeader('Cache-Control', 'no-store');
    const started = performance.now();
    res.on('finish', () => logger.info({
      requestId, method: req.method,
      route: req.route?.path ? `${req.baseUrl}${req.route.path}` : (typeof res.locals.logRoute === 'string' && res.locals.logRoute.length > 0 ? res.locals.logRoute : 'unmatched'),
      status: res.statusCode, durationMs: Math.round(performance.now() - started),
    }, 'request'));
    next();
  });
  app.use(helmet());
  app.use(cors({ origin, methods: ['GET'], credentials: false }));
  app.get('/health/live', (_req, res) => res.json({ status: 'ok' }));
  app.get('/health/ready', async (_req, res) => {
    const results = await Promise.all(Object.values(checks).map(healthy));
    const ready = results.every(Boolean);
    res.status(ready ? 200 : 503).json({ status: ready ? 'ready' : 'unavailable' });
  });
  // Observe completed API responses, including early limiter/origin rejections.
  // No URL, IP, headers, body, account or session identifier enters the collector.
  app.use('/api/v1', (_req, res, next) => {
    res.once('finish', () => telemetry.observe(res.statusCode, res.locals.securitySignal));
    next();
  });
  if (network) app.use('/api/v1', network.guard);
  app.use('/api/v1', rateLimit({
    windowMs: 60_000,
    limit: 1200,
    keyGenerator: rateLimitKey,
    store: createRedisRateLimitStore(undefined, 'ertad:rl:global:'),
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    handler: (_req, res) => res.status(429).json({ error: { code: 'RATE_LIMITED' }, requestId: res.locals.requestId }),
  }));
  app.use('/api/v1', loadSecurityLimits(limitsReader), createApiLimits());
  if (localAdmin) {
    app.use('/api/v1/admin/auth/security/passkeys', express.json({ limit: '64kb' }));
    app.use('/api/v1/admin/decisions', express.json({ limit: '64kb' }));
    app.use('/api/v1/admin/work', express.json({ limit: '64kb' }));
    app.use('/api/v1/admin', express.json({ limit: '16kb' }), localAdmin);
  }
  if (localMobile) {
    app.use('/api/v1/mobile/m4/biometric/complete', express.json({ limit: '3mb' }));
    app.use('/api/v1/mobile/m4/biometric/reauth', express.json({ limit: '3mb' }));
    app.use('/api/v1/mobile/m4/attestation/verify', express.json({ limit: '64kb' }));
    app.use('/api/v1/mobile/decisions', express.json({ limit: '64kb' }));
    app.use('/api/v1/mobile/work', express.json({ limit: '64kb' }));
    app.use('/api/v1/mobile', express.json({ limit: '16kb' }), localMobile);
  }
  app.use('/api/v1', (_req, res) => res.status(401).json({
    error: { code: 'AUTHENTICATION_REQUIRED' }, requestId: res.locals.requestId,
  }));
  app.use((_req, res) => res.status(404).json({ error: { code: 'NOT_FOUND' }, requestId: res.locals.requestId }));
  const operational503Codes = new Set([
    'BIOMETRIC_SERVICE_UNAVAILABLE',
    'MATERIAL_PROCESSOR_BUSY',
    'MATERIAL_PROCESSOR_UNAVAILABLE',
    'GOOGLE_OIDC_NOT_CONFIGURED',
  ]);
  const onError: ErrorRequestHandler = (error, _req, res, _next) => {
    const isOperational503 =
      error?.statusCode === 503 && typeof error?.code === 'string' && operational503Codes.has(error.code);
    const status = isOperational503
      ? 503
      : Number.isInteger(error?.statusCode) && error.statusCode >= 400 && error.statusCode < 500
        ? error.statusCode
        : 500;
    const messages: Record<number, string> = { 400: 'Invalid request', 401: 'Invalid credentials', 403: 'Access denied', 428: 'Re-authentication required', 429: 'Too many requests', 503: 'Service temporarily unavailable' };
    res.status(status).json({ error: {
      code: isOperational503 ? error.code : status === 500 ? 'INTERNAL_ERROR' : error.code ?? (status === 401 ? 'AUTHENTICATION_REQUIRED' : 'REQUEST_REJECTED'),
      message: status === 500 ? 'Service unavailable' : messages[status] ?? 'Request rejected',
    }, requestId: res.locals.requestId });
  };
  app.use(onError);
  return app;
}
