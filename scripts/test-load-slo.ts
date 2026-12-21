import assert from "node:assert/strict";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import type { AddressInfo } from "node:net";
import { loadEnvFile } from "node:process";
import pg from "pg";
import pino from "pino";

loadEnvFile(".env");
const MEMBER_COUNT = Math.max(200, Number(process.env.ERTAD_LOAD_USERS ?? 220) || 220);
const SSE_SOAK_SECONDS = Math.max(32, Number(process.env.ERTAD_SSE_SOAK_SECONDS ?? 35) || 35);
const database = `ertad_load_test_${randomBytes(8).toString("hex")}`;
const pgPort = Number(process.env.ERTAD_POSTGRES_PORT ?? 15432);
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
process.env.ERTAD_DB_POOL_MAX = "40";
process.env.API_KEY_ENCRYPTION_SECRET = randomBytes(32).toString("base64url");
process.env.HMAC_LOOKUP_SECRET = randomBytes(32).toString("base64url");
process.env.DATABASE_URL = `postgresql://ertad_app:${encodeURIComponent(process.env.APP_DB_PASSWORD!)}@127.0.0.1:${pgPort}/${database}`;

const origin = "http://localhost:15173";
const warnings: string[] = [];
process.on("warning", (w) => {
  warnings.push(`${w.name}: ${w.message}`);
});

function percentile(values: number[], pct: number): number {
  if (values.length === 0) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil((pct / 100) * sorted.length) - 1));
  return Math.round(sorted[idx]);
}

function stats(values: number[]) {
  return {
    p50: percentile(values, 50),
    p95: percentile(values, 95),
    p99: percentile(values, 99),
    max: values.length ? Math.round(Math.max(...values)) : 0,
  };
}

let created = false;
let connected = false;
let closeDb: (() => Promise<void>) | undefined;
let server: ReturnType<typeof import("node:http").createServer> | undefined;
let closeAllStreams: (() => void) | undefined;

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
  const { createApp } = await import("../backend/src/app");
  const { createLocalMobileRouter } = await import("../backend/src/modules/mobile/router");
  const { encryptSensitiveValue } = await import("../backend/src/services/secretEncryption");
  const { closeAllRealtimeStreams, publishRealtimeSignal } = await import(
    "../backend/src/modules/communication/realtime"
  );
  closeAllStreams = closeAllRealtimeStreams;

  // Seed org, unit, bundle, position, open named decision, active channel & 220 verified members
  await owner.query("BEGIN");
  const orgId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.organizations(name) VALUES ('Load SLO Org') RETURNING id`,
    )
  ).rows[0].id;
  const unitId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.units(organization_id, parent_id, name, kind, operational_type)
       VALUES ($1, NULL, 'Load Root Unit', 'authority', 'unclassified') RETURNING id`,
      [orgId],
    )
  ).rows[0].id;

  const creatorAdmin = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.admin_users(email, password_hash, role, full_name, is_active)
       VALUES ('load-creator@example.test', '$2b$10$syntheticplaceholderhashvalue00000000000000000000000000', 'admin', 'Load Creator', true)
       RETURNING id`,
    )
  ).rows[0].id;
  const creatorMember = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.member_users(web_account_id, status) VALUES ($1, 'active') RETURNING id`,
      [creatorAdmin],
    )
  ).rows[0].id;

  const bundleId = randomUUID();
  await owner.query(
    `INSERT INTO ertad.permission_bundles(organization_id, id, version)
     VALUES ($1, $2, 1)`,
    [orgId, bundleId],
  );
  for (const perm of ["unit.read", "decision.read", "decision.vote", "channel.read", "channel.post"]) {
    await owner.query(
      `INSERT INTO ertad.permission_grants(organization_id, bundle_id, bundle_version, permission, scope)
       VALUES ($1, $2, 1, $3, 'subtree')`,
      [orgId, bundleId, perm],
    );
  }
  await owner.query(
    `UPDATE ertad.permission_bundles SET status = 'approved' WHERE organization_id = $1 AND id = $2`,
    [orgId, bundleId],
  );
  const positionId = randomUUID();
  await owner.query(
    `INSERT INTO ertad.positions(organization_id, id, unit_id, name, bundle_id, bundle_version)
     VALUES ($1, $2, $3, 'Load Member', $4, 1)`,
    [orgId, positionId, unitId, bundleId],
  );

  const decisionId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.decisions
         (organization_id, unit_id, creator_id, title, description, options, privacy, quorum, closes_at, opened_at, status, scope_path)
       VALUES ($1, $2, $3, 'Load SLO Poll', '220 concurrent vote test', ARRAY['Yes','No'], 'named', 1, now() + interval '1 day', now() - interval '1 minute', 'open', ertad.unit_path($1, $2))
       RETURNING id`,
      [orgId, unitId, creatorMember],
    )
  ).rows[0].id;

  const channelId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.channels(organization_id, unit_id, title, channel_kind, scope_path, creator_id, is_main)
       VALUES ($1, $2, 'Load Main Chat', 'group', ertad.unit_path($1, $2), $3, true) RETURNING id`,
      [orgId, unitId, creatorMember],
    )
  ).rows[0].id;

  type LoadUser = { memberId: string; adminId: string; token: string; csrf: string };
  const users: LoadUser[] = [];
  for (let i = 0; i < MEMBER_COUNT; i++) {
    const email = `load-u-${i}@example.test`;
    const adminId = (
      await owner.query<{ id: string }>(
        `INSERT INTO ertad.admin_users(email, password_hash, role, full_name, is_active)
         VALUES ($1, '$2b$10$syntheticplaceholderhashvalue00000000000000000000000000', 'observer', $2, true)
         RETURNING id`,
        [email, `Load User ${i}`],
      )
    ).rows[0].id;
    const memberId = (
      await owner.query<{ id: string }>(
        `INSERT INTO ertad.member_users(web_account_id, status) VALUES ($1, 'active') RETURNING id`,
        [adminId],
      )
    ).rows[0].id;
    const membershipId = (
      await owner.query<{ id: string }>(
        `INSERT INTO ertad.memberships(organization_id, unit_id, user_id, position_id, bundle_version, status, valid_from)
         VALUES ($1, $2, $3, $4, 1, 'active', now() - interval '1 day') RETURNING id`,
        [orgId, unitId, memberId, positionId],
      )
    ).rows[0].id;
    await owner.query(
      `INSERT INTO ertad.member_identity_proofs
         (member_id, person_uniqueness_hash, assurance_level, citizenship_country, sod_csca_verified, verified_at)
       VALUES ($1, $2, 'biometric_verified', 'GE', true, clock_timestamp())`,
      [memberId, createHash("sha256").update(`load-person-${i}`).digest("hex")],
    );
    await owner.query(
      `INSERT INTO ertad.decision_electorate(organization_id, decision_id, user_id, membership_id)
       VALUES ($1, $2, $3, $4)`,
      [orgId, decisionId, memberId, membershipId],
    );
    const token = randomBytes(32).toString("base64url");
    const csrf = randomBytes(32).toString("base64url");
    await owner.query(
      `INSERT INTO ertad.admin_sessions
         (admin_user_id, token_hash, csrf_token_hash, csrf_token_encrypted, session_kind, user_agent, idle_expires_at, absolute_expires_at, step_up_expires_at)
       VALUES ($1, $2, $3, $4, 'mobile', 'ERTAD Load Test', now() + interval '2 hours', now() + interval '4 hours', now() + interval '2 hours')`,
      [
        adminId,
        createHash("sha256").update(token).digest("hex"),
        createHash("sha256").update(csrf).digest("hex"),
        encryptSensitiveValue(csrf),
      ],
    );
    users.push({ memberId, adminId, token, csrf });
  }
  await owner.query("COMMIT");

  const app = createApp(
    {
      postgres: () => db.checkHealth(),
      redis: async () => {},
      storage: async () => {},
    },
    pino({ level: "silent" }),
    origin,
    undefined,
    {
      guard: (req, res, next) => {
        res.locals.networkSource = "cloudflare";
        res.locals.networkRateKey = String(req.headers["x-sim-client"] ?? "default");
        next();
      },
    } as never,
    undefined,
    undefined,
    createLocalMobileRouter(origin),
  );
  server = app.listen(0, "127.0.0.1");
  await new Promise<void>((r) => server!.once("listening", r));
  const baseUrl = `http://127.0.0.1:${(server.address() as AddressInfo).port}/api/v1/mobile`;

  // Warm up connection pool & measure single-request read baseline
  await Promise.all(Array.from({ length: Math.min(20, MEMBER_COUNT) }, () => db.query("SELECT 1")));
  const singleT0 = performance.now();
  const singleRes = await fetch(`${baseUrl}/decisions/list?organizationId=${orgId}&view=open`, {
    headers: { Authorization: `Bearer ${users[0].token}`, "x-sim-client": "warmup" },
  });
  console.log(`LOAD_SINGLE_READ: status=${singleRes.status} latency=${Math.round(performance.now() - singleT0)}ms`);
  assert.equal(singleRes.status, 200, `Warmup read failed with ${singleRes.status}`);

  // ── Phase 1: 220 concurrent reads ──────────────────────────────────────────
  const readTimes: number[] = [];
  const readStatuses: Record<number, number> = {};
  let read5xx = 0;
  let read2xx = 0;
  await Promise.all(
    users.map(async (u, i) => {
      const t0 = performance.now();
      const res = await fetch(`${baseUrl}/decisions/list?organizationId=${orgId}&view=open`, {
        headers: { Authorization: `Bearer ${u.token}`, "x-sim-client": `u-${i}` },
      });
      readTimes.push(performance.now() - t0);
      readStatuses[res.status] = (readStatuses[res.status] ?? 0) + 1;
      if (res.status >= 200 && res.status < 300) read2xx++;
      if (res.status >= 500) read5xx++;
    }),
  );
  const readStats = stats(readTimes);
  console.log(`LOAD_READ (${MEMBER_COUNT}x): 2xx=${read2xx} 5xx=${read5xx} statuses=${JSON.stringify(readStatuses)} p50=${readStats.p50}ms p95=${readStats.p95}ms p99=${readStats.p99}ms max=${readStats.max}ms`);
  assert.equal(read5xx, 0, "Expected 0 5xx on concurrent reads");
  assert.equal(read2xx, MEMBER_COUNT, "Expected all reads 200");

  // ── Phase 2: 220 concurrent votes on SAME poll ─────────────────────────────
  const voteTimes: number[] = [];
  const voteStatuses: Record<number, number> = {};
  let vote5xx = 0;
  let vote2xx = 0;
  await Promise.all(
    users.map(async (u, i) => {
      const t0 = performance.now();
      const res = await fetch(`${baseUrl}/decisions/vote`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${u.token}`,
          "X-Mobile-Csrf": u.csrf,
          "x-sim-client": `u-${i}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          organizationId: orgId,
          id: decisionId,
          key: randomUUID(),
          choice: i % 2,
        }),
      });
      voteTimes.push(performance.now() - t0);
      voteStatuses[res.status] = (voteStatuses[res.status] ?? 0) + 1;
      if (res.status >= 200 && res.status < 300) vote2xx++;
      if (res.status >= 500) vote5xx++;
    }),
  );
  const voteStats = stats(voteTimes);
  const voteCountDb = (
    await owner.query<{ c: number }>(
      `SELECT count(*)::int AS c FROM ertad.decision_named_votes WHERE organization_id = $1 AND decision_id = $2`,
      [orgId, decisionId],
    )
  ).rows[0].c;
  console.log(`LOAD_VOTE (${MEMBER_COUNT}x): 2xx=${vote2xx} 5xx=${vote5xx} statuses=${JSON.stringify(voteStatuses)} dbRows=${voteCountDb} p50=${voteStats.p50}ms p95=${voteStats.p95}ms p99=${voteStats.p99}ms max=${voteStats.max}ms`);
  assert.equal(vote5xx, 0, "Expected 0 5xx on concurrent votes");
  assert.equal(voteCountDb, MEMBER_COUNT, "Expected exact unique vote count with 0 lost/duplicate votes");

  // Duplicate vote replay probe (10 already-voted members with fresh idempotency keys)
  let replayRejected = 0;
  await Promise.all(
    users.slice(0, 10).map(async (u, i) => {
      const res = await fetch(`${baseUrl}/decisions/vote`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${u.token}`,
          "X-Mobile-Csrf": u.csrf,
          "x-sim-client": `u-${i}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          organizationId: orgId,
          id: decisionId,
          key: randomUUID(),
          choice: 1,
        }),
      });
      if (res.status === 409 || res.status === 400 || res.status === 403) replayRejected++;
    }),
  );
  assert.equal(replayRejected, 10, "Expected all 10 duplicate vote replays to be rejected");

  // ── Phase 3: 220 concurrent channel messages ───────────────────────────────
  const msgTimes: number[] = [];
  const msgStatuses: Record<number, number> = {};
  let msg5xx = 0;
  let msg2xx = 0;
  await Promise.all(
    users.map(async (u, i) => {
      const t0 = performance.now();
      const res = await fetch(`${baseUrl}/channels/post`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${u.token}`,
          "X-Mobile-Csrf": u.csrf,
          "x-sim-client": `u-${i}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          organizationId: orgId,
          id: channelId,
          key: randomUUID(),
          body: `Load message #${i}`,
        }),
      });
      msgTimes.push(performance.now() - t0);
      msgStatuses[res.status] = (msgStatuses[res.status] ?? 0) + 1;
      if (res.status >= 200 && res.status < 300) msg2xx++;
      if (res.status >= 500) msg5xx++;
    }),
  );
  const msgStats = stats(msgTimes);
  const msgCountDb = (
    await owner.query<{ c: number }>(
      `SELECT count(*)::int AS c FROM ertad.channel_messages WHERE organization_id = $1 AND channel_id = $2`,
      [orgId, channelId],
    )
  ).rows[0].c;
  console.log(`LOAD_MSG (${MEMBER_COUNT}x): 2xx=${msg2xx} 5xx=${msg5xx} statuses=${JSON.stringify(msgStatuses)} dbRows=${msgCountDb} p50=${msgStats.p50}ms p95=${msgStats.p95}ms p99=${msgStats.p99}ms max=${msgStats.max}ms`);
  assert.equal(msg5xx, 0, "Expected 0 5xx on concurrent channel messages");
  assert.equal(msgCountDb, MEMBER_COUNT, "Expected exact message count with 0 lost/duplicate messages");

  // ── Phase 4: 220 concurrent SSE streams + fan-out + soak hold ──────────────
  const controllers = users.map(() => new AbortController());
  const readySet = new Set<number>();
  const invalidateSet = new Set<number>();
  const droppedSet = new Set<number>();
  let intentionalClose = false;

  const streamTasks = users.map(async (u, idx) => {
    try {
      const res = await fetch(`${baseUrl}/stream`, {
        headers: { Authorization: `Bearer ${u.token}`, "x-sim-client": `u-${idx}` },
        signal: controllers[idx].signal,
      });
      if (!res.ok || !res.body) {
        droppedSet.add(idx);
        return;
      }
      const reader = res.body.getReader();
      const decoder = new TextDecoder();
      let buf = "";
      while (true) {
        const { done, value } = await reader.read();
        if (done) {
          if (!intentionalClose) droppedSet.add(idx);
          break;
        }
        buf += decoder.decode(value, { stream: true });
        if (buf.includes("event: ready")) readySet.add(idx);
        if (buf.includes("event: invalidate")) invalidateSet.add(idx);
      }
    } catch {
      if (!intentionalClose) droppedSet.add(idx);
    }
  });

  // Wait for all 220 SSE streams to emit `event: ready`
  const readyDeadline = Date.now() + 15_000;
  while (Date.now() < readyDeadline && readySet.size < MEMBER_COUNT) {
    await new Promise((r) => setTimeout(r, 150));
  }
  assert.equal(readySet.size, MEMBER_COUNT, `Expected ${MEMBER_COUNT} ready SSE streams, got ${readySet.size}`);

  // Broadcast invalidation and verify 220/220 receive it
  publishRealtimeSignal({ topic: "channel", organizationId: orgId });
  const invDeadline = Date.now() + 5_000;
  while (Date.now() < invDeadline && invalidateSet.size < MEMBER_COUNT) {
    await new Promise((r) => setTimeout(r, 100));
  }
  assert.equal(invalidateSet.size, MEMBER_COUNT, `Expected ${MEMBER_COUNT} invalidate frames, got ${invalidateSet.size}`);

  // Hold open across 25s heartbeat ping + 30s session recheck
  await new Promise((r) => setTimeout(r, SSE_SOAK_SECONDS * 1000));
  const maxListenersWarnings = warnings.filter((w) => w.includes("MaxListenersExceededWarning"));
  console.log(`LOAD_SSE (${MEMBER_COUNT}x, ${SSE_SOAK_SECONDS}s hold): ready=${readySet.size} invalidated=${invalidateSet.size} drops=${droppedSet.size} maxListenerWarnings=${maxListenersWarnings.length}`);
  assert.equal(droppedSet.size, 0, "Expected 0 unexpected SSE stream drops");
  assert.equal(maxListenersWarnings.length, 0, "Expected 0 MaxListenersExceededWarning");

  intentionalClose = true;
  closeAllRealtimeStreams();
  for (const c of controllers) c.abort();
  await Promise.allSettled(streamTasks);

  console.log("ALL PASSED: 220+ concurrent user load & SSE SLO verification");
} finally {
  if (closeAllStreams) closeAllStreams();
  if (server) await new Promise<void>((r) => server!.close(() => r()));
  if (closeDb) await closeDb().catch(() => {});
  if (connected) await owner.end().catch(() => {});
  if (created) await control.query(`DROP DATABASE IF EXISTS ${database}`).catch(() => {});
  await control.end().catch(() => {});
}
