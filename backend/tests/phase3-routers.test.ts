import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import request from 'supertest';

process.env.NODE_ENV ??= 'test';
process.env.DATABASE_URL ??= 'postgresql://ertad_app:test@127.0.0.1:15432/ertad';
process.env.REDIS_URL ??= 'redis://127.0.0.1:16379/0';
process.env.API_KEY_ENCRYPTION_SECRET ??= 'test-encryption-key-32-chars-long!';
process.env.HMAC_LOOKUP_SECRET ??= 'test-hmac-lookup-secret-32-chars!!';

after(async () => {
  const { close } = await import('../src/db/client.js');
  await close().catch(() => {});
});

test('production routers omit /demo/* and /dev/* even when dev options are requested', async () => {
  const { createAdminApiRouter } = await import('../src/localAdmin.js');
  const { createMobileApiRouter } = await import('../src/modules/mobile/router.js');

  const prevNodeEnv = process.env.NODE_ENV;
  process.env.NODE_ENV = 'production';
  try {
    const adminRouter = createAdminApiRouter('https://ertad.example.ge', {
      enableLocalDemo: true,
    });
    const mobileRouter = createMobileApiRouter('https://ertad.example.ge', {
      enableDevBridge: true,
    });

    const app = express();
    app.use(express.json());
    app.use('/api/v1/admin', adminRouter);
    app.use('/api/v1/mobile', mobileRouter);

    const demoRes = await request(app)
      .post('/api/v1/admin/demo/login')
      .set('Origin', 'https://ertad.example.ge')
      .send({ accountId: '11111111-1111-4111-8111-111111111111' });
    assert.equal(demoRes.status, 404);

    const devPersonas = await request(app).get('/api/v1/mobile/dev/personas');
    assert.equal(devPersonas.status, 404);

    const devLogin = await request(app)
      .post('/api/v1/mobile/dev/login')
      .send({ personaId: '11111111-1111-4111-8111-111111111111' });
    assert.equal(devLogin.status, 404);
  } finally {
    process.env.NODE_ENV = prevNodeEnv;
  }
});
