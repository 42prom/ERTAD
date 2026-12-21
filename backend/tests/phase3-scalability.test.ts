import { readConfig } from '../src/config';
import { dispatchSingleDelivery } from '../src/services/notificationDispatcher';
import { startNotificationDispatcher } from '../src/services/notificationDispatcher';
import { createRedisRateLimitStore } from '../src/modules/security/redisRateLimitStore';
import { evaluateInHouseFaceMatch } from '../src/modules/mobile/biometricEvaluator';
import { encryptSensitiveValue } from '../src/services/secretEncryption';

describe('Phase 3 scalability, production boot, and worker separation', () => {
  const baseProdEnv: Record<string, string> = {
    NODE_ENV: 'production',
    ERTAD_PRODUCTION_READY: 'true',
    DATABASE_URL: 'postgresql://ertad_app:secret@postgres:5432/ertad',
    REDIS_URL: 'redis://:secret@redis:6379/0',
    STORAGE_HEALTH_URL: 'http://storage:8333/healthz',
    WEB_ORIGIN: 'https://ertad.example.ge',
    API_KEY_ENCRYPTION_SECRET: 'prod-encryption-secret-must-be-at-least-32-chars!',
    HMAC_LOOKUP_SECRET: 'prod-hmac-lookup-secret-must-differ-from-aes-key!',
  };

  describe('readConfig production gates', () => {
    it('fails closed when production flags, HTTPS origin, or distinct secrets are missing', () => {
      expect(() =>
        readConfig({ ...baseProdEnv, ERTAD_PRODUCTION_READY: 'false' })
      ).toThrow(/ERTAD_PRODUCTION_READY/);

      expect(() =>
        readConfig({ ...baseProdEnv, WEB_ORIGIN: 'http://ertad.example.ge' })
      ).toThrow(/HTTPS/);

      expect(() =>
        readConfig({ ...baseProdEnv, ERTAD_LOCAL_ADMIN: 'true' })
      ).toThrow(/forbidden in production/);

      expect(() =>
        readConfig({ ...baseProdEnv, ERTAD_ALLOW_DEV_ATTESTATION: 'true' })
      ).toThrow(/forbidden in production/);

      expect(() =>
        readConfig({ ...baseProdEnv, ERTAD_ALLOW_SYNTHETIC_BIOMETRIC: 'true' })
      ).toThrow(/forbidden in production/);

      expect(() =>
        readConfig({
          ...baseProdEnv,
          HMAC_LOOKUP_SECRET: baseProdEnv.API_KEY_ENCRYPTION_SECRET,
        })
      ).toThrow(/differ/);
    });

    it('accepts hardened production config and defaults embedded workers to off', () => {
      const cfg = readConfig(baseProdEnv);
      expect(cfg.mode).toBe('production');
      expect(cfg.enableAdminApi).toBe(true);
      expect(cfg.enableMobileApi).toBe(true);
      expect(cfg.runEmbeddedWorkers).toBe(false);
      expect(cfg.host).toBe('0.0.0.0');

      const withWorkers = readConfig({
        ...baseProdEnv,
        ERTAD_RUN_EMBEDDED_WORKERS: 'true',
      });
      expect(withWorkers.runEmbeddedWorkers).toBe(true);
    });
  });

  describe('worker dispatcher lifecycle', () => {
    it('stops cleanly via async stop handle without throwing', async () => {
      const stop = startNotificationDispatcher(60_000);
      await expect(stop()).resolves.toBeUndefined();
    });

    it('keeps standalone worker interval referenced when unref=false and unrefs by default', async () => {
      const intervalSpy = jest.spyOn(globalThis, 'setInterval');
      try {
        const stopDefault = startNotificationDispatcher(60_000);
        const defaultTimer = intervalSpy.mock.results[0]?.value as NodeJS.Timeout;
        expect(defaultTimer.hasRef()).toBe(false);
        await stopDefault();

        const stopStandalone = startNotificationDispatcher(60_000, { unref: false });
        const standaloneTimer = intervalSpy.mock.results[1]?.value as NodeJS.Timeout;
        expect(standaloneTimer.hasRef()).toBe(true);
        await stopStandalone();
      } finally {
        intervalSpy.mockRestore();
      }
    });
  });

  describe('Section 7.2 chaos & fail-closed resilience primitives', () => {
    it('createRedisRateLimitStore falls back to MemoryStore when Redis is down or throws', async () => {
      const fakeDown = {
        isReady: false,
        incr: jest.fn(),
        decr: jest.fn(),
        pExpire: jest.fn(),
        pTTL: jest.fn(),
        del: jest.fn(),
      };
      const storeDown = createRedisRateLimitStore(fakeDown, 'test:down:');
      storeDown.init?.({ windowMs: 60_000 } as never);
      expect((await storeDown.increment('ip-1')).totalHits).toBe(1);
      expect((await storeDown.increment('ip-1')).totalHits).toBe(2);
      expect(fakeDown.incr).not.toHaveBeenCalled();

      const fakeThrow = {
        isReady: true,
        incr: jest.fn().mockRejectedValue(new Error('ECONNRESET')),
        decr: jest.fn().mockRejectedValue(new Error('ECONNRESET')),
        pExpire: jest.fn(),
        pTTL: jest.fn(),
        del: jest.fn().mockResolvedValue(0),
      };
      const storeThrow = createRedisRateLimitStore(fakeThrow, 'test:throw:');
      storeThrow.init?.({ windowMs: 60_000 } as never);
      expect((await storeThrow.increment('ip-2')).totalHits).toBe(1);
      expect((await storeThrow.increment('ip-2')).totalHits).toBe(2);
    });

    it('dispatchSingleDelivery retries with exponential backoff on HTTP 503/429 and network errors', async () => {
      const prevSecret = process.env.API_KEY_ENCRYPTION_SECRET;
      process.env.API_KEY_ENCRYPTION_SECRET = 'unit-test-aes-key-at-least-32-chars!!';
      try {
        const item = {
          deliveryId: 'd-1',
          outboxId: 'o-1',
          channel: 'telegram' as const,
          attempts: 1,
          kind: 'announcement',
          title: 'Chaos test',
          handleCipher: encryptSensitiveValue('123456'),
          publicConfig: {},
          secretCipher: encryptSensitiveValue('bot-token-test'),
        };
        const r503 = await dispatchSingleDelivery(item, async () => ({ ok: false, status: 503 }));
        expect(r503).toEqual({ outcome: 'retry', error: 'HTTP_503', retrySeconds: 30 });

        const r429 = await dispatchSingleDelivery(
          { ...item, attempts: 2 },
          async () => ({ ok: false, status: 429 })
        );
        expect(r429).toEqual({ outcome: 'retry', error: 'HTTP_429', retrySeconds: 60 });

        const rNet = await dispatchSingleDelivery(item, async () => {
          throw new Error('ENOTFOUND');
        });
        expect(rNet).toEqual({ outcome: 'retry', error: 'NETWORK_ERROR', retrySeconds: 30 });
      } finally {
        if (prevSecret === undefined) delete process.env.API_KEY_ENCRYPTION_SECRET;
        else process.env.API_KEY_ENCRYPTION_SECRET = prevSecret;
      }
    });

    it('evaluateInHouseFaceMatch returns evaluated=false (never synthetic pass) when service is unreachable', async () => {
      const prevUrl = process.env.BIOMETRIC_SERVICE_URL;
      process.env.BIOMETRIC_SERVICE_URL = 'http://127.0.0.1:19999';
      try {
        const sample = 'A'.repeat(200);
        const result = await evaluateInHouseFaceMatch(sample, sample);
        expect(result.evaluated).toBe(false);
        expect(result.score).toBeUndefined();
      } finally {
        if (prevUrl === undefined) delete process.env.BIOMETRIC_SERVICE_URL;
        else process.env.BIOMETRIC_SERVICE_URL = prevUrl;
      }
    });
  });
});
