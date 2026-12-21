import { createHash, createSign, generateKeyPairSync } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from '@jest/globals';
import express, { Router } from 'express';
import pino from 'pino';
import request from 'supertest';
import { createApp } from '../src/app';
import { readConfig } from '../src/config';
import { createNetworkControl, type NetworkSettings } from '../src/modules/security/networkControl';
import { verifyAssertionSignature } from '../src/services/webauthn';

describe('Stage 1 & 2 security and infrastructure hardening', () => {
  it('config validates production biometric enforcement, docker private-net host, and TRUST_PROXY_HOPS', () => {
    const prodBase: NodeJS.ProcessEnv = {
      NODE_ENV: 'production',
      ERTAD_PRODUCTION_READY: 'true',
      DATABASE_URL: 'postgresql://u:p@db:5432/ertad',
      REDIS_URL: 'redis://:p@redis:6379/0',
      STORAGE_HEALTH_URL: 'http://storage:8333/healthz',
      WEB_ORIGIN: 'https://ertad.example.ge',
      API_KEY_ENCRYPTION_SECRET: 'a'.repeat(32),
      HMAC_LOOKUP_SECRET: 'b'.repeat(32),
    };

    expect(() =>
      readConfig({ ...prodBase, ERTAD_ENFORCE_MOBILE_BIOMETRIC: 'false' })
    ).toThrow(/ERTAD_ENFORCE_MOBILE_BIOMETRIC=false/);

    const prodCfg = readConfig({ ...prodBase, TRUST_PROXY_HOPS: '2' });
    expect(prodCfg.trustProxy).toBe(2);

    const devBase: NodeJS.ProcessEnv = {
      NODE_ENV: 'development',
      ERTAD_LOCAL_ADMIN: 'true',
      HOST: '0.0.0.0',
      DATABASE_URL: 'postgresql://u:p@127.0.0.1:5432/ertad',
      REDIS_URL: 'redis://:p@127.0.0.1:6379/0',
      STORAGE_HEALTH_URL: 'http://127.0.0.1:19000/healthz',
      WEB_ORIGIN: 'http://127.0.0.1:15173',
      API_KEY_ENCRYPTION_SECRET: 'c'.repeat(32),
    };
    expect(() => readConfig(devBase)).toThrow(/loopback API listener/);

    const dockerCfg = readConfig({ ...devBase, ERTAD_DOCKER_PRIVATE_NET: 'true' });
    expect(dockerCfg.host).toBe('0.0.0.0');
    expect(dockerCfg.trustProxy).toBe(false);
  });

  it('networkControl trusts private Docker bridge proxies with valid token and rejects public/unauthenticated hops', async () => {
    const proxySecret = 'p'.repeat(40);
    const ipSecret = 'k'.repeat(40);
    const off: NetworkSettings = { mode: 'off', countries: [], blocked: [], exceptions: [] };
    const guard = createNetworkControl(
      proxySecret,
      ipSecret,
      async () => ({ version: 1, settings: off }),
      true
    ).guard;

    const appForPeer = (remoteAddr: string) => {
      const api = express();
      api.use((req, _res, next) => {
        Object.defineProperty(req.socket, 'remoteAddress', { value: remoteAddr, configurable: true });
        next();
      });
      api.use(guard);
      api.get('/test', (_req, res) => res.json({ ok: true }));
      return api;
    };

    await request(appForPeer('172.18.0.5'))
      .get('/test')
      .set('Host', 'ertad.example.ge')
      .set('x-ertad-proxy-token', proxySecret)
      .set('x-ertad-source', 'cloudflare')
      .set('x-ertad-client-ip', '198.51.100.12')
      .set('x-ertad-country', 'GE')
      .expect(200);

    await request(appForPeer('203.0.113.9'))
      .get('/test')
      .set('Host', 'ertad.example.ge')
      .set('x-ertad-proxy-token', proxySecret)
      .set('x-ertad-source', 'cloudflare')
      .set('x-ertad-client-ip', '198.51.100.12')
      .set('x-ertad-country', 'GE')
      .expect(403);

    // Direct bypass remains loopback-only even without proxy headers
    await request(appForPeer('172.18.0.5'))
      .get('/test')
      .set('Host', 'localhost:13000')
      .expect(403);
  });

  it('verifyAssertionSignature enforces User Verification bit (0x04) when required', () => {
    const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
    const spki = publicKey.export({ type: 'spki', format: 'pem' }).toString();
    const challenge = Buffer.from('test-challenge-32-bytes-long-value').toString('base64url');
    const origin = 'https://ertad.example.ge';
    const rpId = 'ertad.example.ge';

    const clientDataBuf = Buffer.from(
      JSON.stringify({ type: 'webauthn.get', challenge, origin }),
      'utf8'
    );
    const buildAuthData = (flags: number) => {
      const rpHash = createHash('sha256').update(rpId).digest();
      const counter = Buffer.alloc(4);
      counter.writeUInt32BE(1, 0);
      return Buffer.concat([rpHash, Buffer.from([flags]), counter]);
    };
    const signAuthData = (authData: Buffer) => {
      const hash = createHash('sha256').update(clientDataBuf).digest();
      const s = createSign('SHA256');
      s.update(Buffer.concat([authData, hash]));
      return s.sign(privateKey).toString('base64url');
    };

    const upOnlyData = buildAuthData(0x01);
    const upOnlySig = signAuthData(upOnlyData);

    expect(() =>
      verifyAssertionSignature({
        clientDataJSON: clientDataBuf.toString('base64url'),
        authenticatorData: upOnlyData.toString('base64url'),
        signature: upOnlySig,
        expectedChallenge: challenge,
        expectedOrigins: [origin],
        rpId,
        publicKeySpki: spki,
        algorithm: -7,
        previousSignCount: 0,
        requireUserVerification: true,
      })
    ).toThrow('MISSING_USER_VERIFICATION');

    const uvData = buildAuthData(0x05);
    const uvSig = signAuthData(uvData);
    expect(
      verifyAssertionSignature({
        clientDataJSON: clientDataBuf.toString('base64url'),
        authenticatorData: uvData.toString('base64url'),
        signature: uvSig,
        expectedChallenge: challenge,
        expectedOrigins: [origin],
        rpId,
        publicKeySpki: spki,
        algorithm: -7,
        previousSignCount: 0,
        requireUserVerification: true,
      })
    ).toEqual({ signCount: 1 });
  });

  it('admin/nginx.conf allows blob media/PDF previews, 26m upload limit, and HTTP/1.1 SSE', () => {
    const nginx = readFileSync(resolve(__dirname, '..', '..', 'admin', 'nginx.conf'), 'utf8');
    expect(nginx).toContain("img-src 'self' data: blob:;");
    expect(nginx).toContain("media-src 'self' blob:;");
    expect(nginx).toContain("frame-src 'self' blob:;");
    expect(nginx).toContain('client_max_body_size 26m;');
    expect(nginx).not.toContain('chunked_transfer_encoding off;');
  });

  it('biometric-service/main.py fails closed unless BIOMETRIC_SERVICE_ALLOW_INSECURE_LOCAL is true', () => {
    const py = readFileSync(resolve(__dirname, '..', '..', 'biometric-service', 'main.py'), 'utf8');
    expect(py).toContain('BIOMETRIC_SERVICE_ALLOW_INSECURE_LOCAL');
    expect(py).toContain('status_code=503');
  });

  it('0101_security_and_integrity_hardening.sql includes all required security/integrity constructs', () => {
    const sql = readFileSync(
      resolve(__dirname, '..', 'db', 'foundation', '0101_security_and_integrity_hardening.sql'),
      'utf8'
    );
    expect(sql).toContain('NO FORCE ROW LEVEL SECURITY');
    expect(sql).toContain('public.app_attest_keys');
    expect(sql).toContain('m.valid_until IS NULL OR m.valid_until>clock_timestamp()');
    expect(sql).toContain('participation < floor_min');
    expect(sql).toContain('mfa_secret_encrypted = NULL');
    expect(sql).toContain('ertad.member_identity_disclosure_grants');
    expect(sql).toContain('ertad.member_has_identity_grant');
    expect(sql).toContain('ertad.decision_visible');
    expect(sql).toContain('ertad.work_visible');
    expect(sql).not.toContain('752991884322001');
  });

  it('logs res.locals.logRoute on middleware 403 rejections instead of "unmatched" without query strings or IDs', async () => {
    const entries: Array<Record<string, unknown>> = [];
    const destination = {
      write(chunk: string) {
        for (const line of chunk.split('\n').filter(Boolean)) {
          entries.push(JSON.parse(line) as Record<string, unknown>);
        }
      },
    };
    const logger = pino({ level: 'info' }, destination as unknown as pino.DestinationStream);
    const mobileStub = Router();
    mobileStub.use('/channels', (req, res) => {
      res.locals.logRoute = req.baseUrl || '/api/v1/mobile';
      res.status(403).json({ error: { code: 'BIOMETRIC_VERIFICATION_REQUIRED' } });
    });
    const ok = async () => true;
    const app = createApp(
      { postgres: ok, redis: ok, storage: ok },
      logger,
      'http://127.0.0.1:15173',
      undefined,
      undefined,
      undefined,
      undefined,
      mobileStub
    );

    const secretQuery = 'token=secret-query-123&memberId=00000000-0000-4000-8000-000000000099';
    const res = await request(app).get(`/api/v1/mobile/channels/private-99?${secretQuery}`);
    expect(res.status).toBe(403);

    const reqLogs = entries.filter((e) => e.msg === 'request');
    expect(reqLogs).toHaveLength(1);
    expect(reqLogs[0]?.route).toBe('/api/v1/mobile/channels');
    expect(reqLogs[0]?.status).toBe(403);
    const serialized = JSON.stringify(reqLogs[0]);
    expect(serialized).not.toContain('unmatched');
    expect(serialized).not.toContain('secret-query-123');
    expect(serialized).not.toContain('private-99');
  });
});
