import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { loadEnvFile } from "node:process";
import pg from "pg";
import { createClient } from "redis";
import request from "supertest";
import pino from "pino";

loadEnvFile(".env");
const database = `ertad_chaos_test_${randomBytes(8).toString("hex")}`;
const pgPort = Number(process.env.ERTAD_POSTGRES_PORT ?? 15432);
const redisPort = Number(process.env.ERTAD_REDIS_PORT ?? 16379);
const config = {
  host: "127.0.0.1",
  port: pgPort,
  user: "ertad_owner",
  password: process.env.POSTGRES_PASSWORD,
};
const control = new pg.Client({ ...config, database: "ertad" });
const owner = new pg.Client({
  ...config,
  database,
  options: "-c search_path=ertad,public",
});

process.env.NODE_ENV = "test";
process.env.ERTAD_WEB_DEMO = "true";
process.env.ERTAD_REQUIRE_INHOUSE_BIOMETRIC = "true";
process.env.ERTAD_ALLOW_SYNTHETIC_BIOMETRIC = "false";
process.env.BIOMETRIC_SERVICE_URL = "http://127.0.0.1:19999";
process.env.API_KEY_ENCRYPTION_SECRET = randomBytes(32).toString("base64url");
process.env.HMAC_LOOKUP_SECRET = randomBytes(32).toString("base64url");
process.env.DATABASE_URL = `postgresql://ertad_app:${encodeURIComponent(process.env.APP_DB_PASSWORD!)}@127.0.0.1:${pgPort}/${database}`;
process.env.REDIS_URL = `redis://:${encodeURIComponent(process.env.REDIS_PASSWORD!)}@127.0.0.1:${redisPort}/0`;

const origin = "http://localhost:15173";
const base = "/api/v1/admin";
const mobileBase = "/api/v1/mobile";

let created = false;
let connected = false;
let redisStopped = false;
let closeDb: (() => Promise<void>) | undefined;
let redisClient: ReturnType<typeof createClient> | undefined;

await control.connect();
try {
  await control.query(`CREATE DATABASE ${database}`);
  created = true;
  execFileSync(
    process.execPath,
    ["--import", "tsx", "backend/src/migrate.ts"],
    {
      stdio: "pipe",
      env: {
        ...process.env,
        MIGRATION_DATABASE_URL: `postgresql://ertad_owner:${encodeURIComponent(process.env.POSTGRES_PASSWORD!)}@127.0.0.1:${pgPort}/${database}`,
      },
    },
  );
  await owner.connect();
  connected = true;

  const db = await import("../backend/src/db/client");
  closeDb = db.close;
  const { setRateLimitRedisClient } = await import("../backend/src/modules/security/redisRateLimitStore");
  const { dispatchSingleDelivery } = await import("../backend/src/services/notificationDispatcher");
  const { encryptSensitiveValue } = await import("../backend/src/services/secretEncryption");
  const { createApp } = await import("../backend/src/app");
  const { createLocalAdminRouter } = await import("../backend/src/localAdmin");
  const { createLocalMobileRouter } = await import("../backend/src/modules/mobile/router");
  const { seedWebDemo } = await import("./web-demo-fixture");
  const { enableDemoMembers } = await import("./web-demo-members");

  await owner.query("BEGIN");
  const access = await seedWebDemo(owner);
  await enableDemoMembers(owner, access);
  await owner.query("COMMIT");

  // Connect real Redis client against ERTAD Redis
  redisClient = createClient({ url: process.env.REDIS_URL, socket: { reconnectStrategy: () => 500 } });
  redisClient.on("error", () => {}); // Expected during Scenario 1 outage
  await redisClient.connect();
  setRateLimitRedisClient(redisClient as never);

  let storageHealthy = true;
  const app = createApp(
    {
      postgres: () => db.checkHealth(),
      redis: async () => {
        if (!redisClient?.isReady) throw new Error("Redis down");
        await redisClient.ping();
      },
      storage: async () => {
        if (!storageHealthy) throw new Error("Storage down");
      },
    },
    pino({ level: "silent" }),
    origin,
    createLocalAdminRouter(origin, () => access),
    undefined,
    undefined,
    undefined,
    createLocalMobileRouter(origin),
  );

  const adminAgent = request.agent(app);
  const login = await adminAgent
    .post(`${base}/demo/login`)
    .set("Origin", origin)
    .send({ accountId: access.accounts[0].id })
    .expect(200);
  await adminAgent
    .post(`${base}/demo/step-up`)
    .set("Origin", origin)
    .set("X-Admin-Csrf", login.body.csrfToken)
    .send({})
    .expect(200);

  // Baseline ready check
  await request(app).get("/health/ready").expect(200);
  await adminAgent
    .get(`${base}/members/list`)
    .query({ organizationId: access.organizationId })
    .expect(200);

  // ── Scenario 1: Real ERTAD Redis stop & MemoryStore fallback ───────────────
  execFileSync("docker", ["compose", "stop", "redis"], { stdio: "pipe", windowsHide: true });
  redisStopped = true;
  await new Promise((r) => setTimeout(r, 800));

  await request(app).get("/health/live").expect(200);
  await request(app).get("/health/ready").expect(503);
  for (let i = 0; i < 5; i++) {
    await adminAgent
      .get(`${base}/members/list`)
      .query({ organizationId: access.organizationId })
      .expect(200);
  }
  console.log("PASS 1. Redis outage: MemoryStore fallback kept API 200 (0x 500) while /health/ready=503");

  execFileSync("docker", ["compose", "start", "redis"], { stdio: "pipe", windowsHide: true });
  redisStopped = false;
  const redisDeadline = Date.now() + 30_000;
  let redisRecovered = false;
  while (Date.now() < redisDeadline) {
    const r = await request(app).get("/health/ready");
    if (r.status === 200) {
      redisRecovered = true;
      break;
    }
    await new Promise((res) => setTimeout(res, 500));
  }
  assert.ok(redisRecovered, "Redis did not recover within 30s");
  console.log("PASS 1b. Redis recovered and /health/ready returned 200");

  // ── Scenario 2: PostgreSQL connection drop (57P01) ─────────────────────────
  await db.query("SELECT 1");
  const terminated = await owner.query<{ count: number }>(
    `SELECT count(*)::int AS count
       FROM (
         SELECT pg_terminate_backend(pid)
           FROM pg_stat_activity
          WHERE datname = $1
            AND usename = 'ertad_app'
            AND pid <> pg_backend_pid()
       ) t`,
    [database],
  );
  assert.ok(terminated.rows[0].count >= 1, "Expected at least 1 active ertad_app backend to terminate");

  await request(app).get("/health/ready").expect(200);
  await adminAgent
    .get(`${base}/members/list`)
    .query({ organizationId: access.organizationId })
    .expect(200);
  console.log(`PASS 2. PostgreSQL 57P01 disconnect (${terminated.rows[0].count} backends terminated): pool recovered with 200`);

  // ── Scenario 3: biometric-service unreachable -> fail-closed 503 ───────────
  const memberId = access.accounts[2].memberId;
  const token = randomBytes(32).toString("base64url");
  const csrf = randomBytes(32).toString("base64url");
  const tokenHash = createHash("sha256").update(token).digest("hex");
  const csrfHash = createHash("sha256").update(csrf).digest("hex");
  const adminUserId = access.accounts[2].id;
  await owner.query(
    `INSERT INTO ertad.admin_sessions
       (admin_user_id, token_hash, csrf_token_hash, csrf_token_encrypted, session_kind, user_agent, idle_expires_at, absolute_expires_at)
     VALUES ($1, $2, $3, $4, 'mobile', 'ERTAD Chaos Test', now() + interval '1 hour', now() + interval '2 hours')`,
    [adminUserId, tokenHash, csrfHash, encryptSensitiveValue(csrf)],
  );
  const validImg = Buffer.alloc(160, 0x42).toString("base64");
  const bioRes = await request(app)
    .post(`${mobileBase}/m4/biometric/complete`)
    .set("Authorization", `Bearer ${token}`)
    .set("X-Mobile-Csrf", csrf)
    .send({
      documentKind: "eid_card",
      documentNumber: "CHAOS1234",
      citizenshipCountry: "GE",
      personSubjectKey: `chaos-${memberId}`,
      sodCscaVerified: true,
      livenessScore: 0.99,
      faceMatchScore: 0.99,
      docPortraitBase64: validImg,
      selfieBase64: validImg,
    });
  assert.equal(
    bioRes.status,
    503,
    `Expected fail-closed 503 when biometric-service unreachable, got ${bioRes.status}: ${JSON.stringify(bioRes.body)}`,
  );
  assert.equal(bioRes.body?.code ?? bioRes.body?.error?.code, "BIOMETRIC_SERVICE_UNAVAILABLE");
  console.log("PASS 3. Unreachable biometric-service failed closed with 503 BIOMETRIC_SERVICE_UNAVAILABLE");

  // ── Scenario 4: SeaweedFS / FCM outage -> non-blocking API & worker retry ──
  storageHealthy = false;
  await request(app).get("/health/live").expect(200);
  await request(app).get("/health/ready").expect(503);
  await adminAgent
    .get(`${base}/members/list`)
    .query({ organizationId: access.organizationId })
    .expect(200);
  storageHealthy = true;

  const delivery = {
    deliveryId: "chaos-del-1",
    outboxId: "chaos-out-1",
    channel: "telegram" as const,
    attempts: 1,
    kind: "announcement",
    title: "Chaos notification",
    handleCipher: encryptSensitiveValue("999001"),
    publicConfig: {},
    secretCipher: encryptSensitiveValue("fake-bot-secret"),
  };
  const r503 = await dispatchSingleDelivery(delivery, async () => ({ ok: false, status: 503 }));
  const rNet = await dispatchSingleDelivery(delivery, async () => {
    throw new Error("ECONNREFUSED");
  });
  assert.deepEqual(r503, { outcome: "retry", error: "HTTP_503", retrySeconds: 30 });
  assert.deepEqual(rNet, { outcome: "retry", error: "NETWORK_ERROR", retrySeconds: 30 });
  console.log("PASS 4. Storage outage kept API 200 (/health/ready=503) & FCM/notification worker scheduled retry safely");

  console.log("ALL PASSED: 4 chaos resilience scenarios");
} finally {
  if (redisStopped) {
    try {
      execFileSync("docker", ["compose", "start", "redis"], { stdio: "pipe", windowsHide: true });
    } catch { /* best-effort restore */ }
  }
  if (redisClient) {
    await redisClient.quit().catch(() => {});
  }
  if (closeDb) await closeDb().catch(() => {});
  if (connected) await owner.end().catch(() => {});
  if (created) await control.query(`DROP DATABASE IF EXISTS ${database}`).catch(() => {});
  await control.end().catch(() => {});
}
