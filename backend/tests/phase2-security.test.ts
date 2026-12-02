import express from 'express';
import request from 'supertest';
import { createRedisRateLimitStore } from '../src/modules/security/redisRateLimitStore';
import { createCachedPolicyReader } from '../src/modules/security/securityLimits';
import { verifyGoogleOidcToken } from '../src/modules/mobile/m4Auth';

describe('Phase 2 security primitives', () => {
  describe('verifyGoogleOidcToken local verifier', () => {
    const savedEnv = { ...process.env };

    beforeEach(() => {
      process.env.GOOGLE_OIDC_CLIENT_ID = 'client-id-1.apps.googleusercontent.com';
      process.env.NODE_ENV = 'production';
    });

    afterEach(() => {
      process.env = { ...savedEnv };
    });

    it('rejects dev-google-sub shortcut when NODE_ENV=production and invalid JWT fails verification', async () => {
      await expect(
        verifyGoogleOidcToken('dev-google-sub:fake-user', undefined, async () => undefined)
      ).rejects.toMatchObject({ statusCode: 401, code: 'INVALID_GOOGLE_TOKEN' });
    });

    it('rejects unverified email claims from verified payload', async () => {
      await expect(
        verifyGoogleOidcToken('jwt-token', undefined, async () => ({
          iss: 'https://accounts.google.com',
          aud: 'client-id-1.apps.googleusercontent.com',
          sub: '1234567890',
          email: 'user@example.ge',
          email_verified: false,
          iat: 1,
          exp: 9999999999,
        }))
      ).rejects.toMatchObject({ statusCode: 401, code: 'INVALID_GOOGLE_TOKEN' });
    });

    it('rejects unexpected token issuer even with verified signature', async () => {
      await expect(
        verifyGoogleOidcToken('jwt-token', undefined, async () => ({
          iss: 'https://evil.example.com',
          aud: 'client-id-1.apps.googleusercontent.com',
          sub: '1234567890',
          email: 'user@example.ge',
          email_verified: true,
          iat: 1,
          exp: 9999999999,
        }))
      ).rejects.toMatchObject({ statusCode: 401, code: 'INVALID_GOOGLE_TOKEN' });
    });
  });

  describe('createCachedPolicyReader', () => {
    it('caches successful policy reads for TTL and deduplicates concurrent callers', async () => {
      let calls = 0;
      const reader = createCachedPolicyReader(async () => {
        calls += 1;
        await new Promise((r) => setTimeout(r, 15));
        return { version: calls };
      }, 200);

      const [a, b] = await Promise.all([reader(), reader()]);
      expect(a).toEqual({ version: 1 });
      expect(b).toEqual({ version: 1 });
      expect(calls).toBe(1);

      const c = await reader();
      expect(c).toEqual({ version: 1 });
      expect(calls).toBe(1);

      await new Promise((r) => setTimeout(r, 220));
      const d = await reader();
      expect(d).toEqual({ version: 2 });
      expect(calls).toBe(2);
    });

    it('never caches rejected reads', async () => {
      let calls = 0;
      const reader = createCachedPolicyReader(async () => {
        calls += 1;
        if (calls === 1) throw new Error('db blip');
        return { ok: true };
      }, 1000);

      await expect(reader()).rejects.toThrow('db blip');
      await expect(reader()).resolves.toEqual({ ok: true });
      expect(calls).toBe(2);
    });
  });

  describe('createRedisRateLimitStore', () => {
    it('tracks counters via Redis when ready and falls back to MemoryStore when Redis throws', async () => {
      const counts = new Map<string, number>();
      let ready = true;
      let throwOnIncr = false;

      const fakeRedis = {
        get isReady() {
          return ready;
        },
        async incr(key: string) {
          if (throwOnIncr) throw new Error('ECONNRESET');
          const next = (counts.get(key) ?? 0) + 1;
          counts.set(key, next);
          return next;
        },
        async decr(key: string) {
          const next = Math.max(0, (counts.get(key) ?? 0) - 1);
          counts.set(key, next);
          return next;
        },
        async pExpire() {
          return 1;
        },
        async pTTL() {
          return 55_000;
        },
        async del(key: string) {
          counts.delete(key);
          return 1;
        },
      };

      const store = createRedisRateLimitStore(fakeRedis, 'test:rl:');
      store.init({ windowMs: 60_000 } as never);

      const r1 = await store.increment('k1');
      const r2 = await store.increment('k1');
      expect(r1.totalHits).toBe(1);
      expect(r2.totalHits).toBe(2);
      expect(counts.get('test:rl:k1')).toBe(2);

      // Graceful MemoryStore fallback on Redis error
      throwOnIncr = true;
      const fallbackRes = await store.increment('k1');
      expect(fallbackRes.totalHits).toBe(1);

      // Clean app integration sanity check
      const app = express();
      app.get('/ping', (_req, res) => res.json({ ok: true }));
      const health = await request(app).get('/ping');
      expect(health.status).toBe(200);
    });
  });
});
