import { readConfig } from '../src/config';
import { startNotificationDispatcher } from '../src/services/notificationDispatcher';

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
  });
});
