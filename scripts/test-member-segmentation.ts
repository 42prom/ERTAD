import assert from "node:assert/strict";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import { loadEnvFile } from "node:process";
import pg from "pg";
import request from "supertest";
import pino from "pino";

loadEnvFile(".env");
const database = `ertad_seg_test_${randomBytes(8).toString("hex")}`;
const port = Number(process.env.ERTAD_POSTGRES_PORT ?? 15432);
const config = {
  host: "127.0.0.1",
  port,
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
process.env.API_KEY_ENCRYPTION_SECRET = randomBytes(32).toString("base64url");
process.env.DATABASE_URL = `postgresql://ertad_app:${encodeURIComponent(process.env.APP_DB_PASSWORD!)}@127.0.0.1:${port}/${database}`;

const origin = "http://localhost:15173";
const base = "/api/v1/admin";
let created = false;
let connected = false;
let close: (() => Promise<void>) | undefined;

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
        MIGRATION_DATABASE_URL: `postgresql://ertad_owner:${encodeURIComponent(process.env.POSTGRES_PASSWORD!)}@127.0.0.1:${port}/${database}`,
      },
    },
  );
  await owner.connect();
  connected = true;

  const db = await import("../backend/src/db/client");
  close = db.close;
  const { seedWebDemo } = await import("./web-demo-fixture");
  const { enableDemoWork } = await import("./web-demo-work");
  const { enableDemoCollective } = await import("./web-demo-collective");
  const { enableDemoContribution } = await import("./web-demo-contribution");
  const { enableDemoMembers } = await import("./web-demo-members");
  const { encryptSensitiveValue } = await import("../backend/src/services/secretEncryption");

  await owner.query("BEGIN");
  const access = await seedWebDemo(owner);
  await enableDemoWork(owner, access);
  await enableDemoCollective(owner, access);
  await enableDemoContribution(owner, access);
  await enableDemoMembers(owner, access);
  await owner.query("COMMIT");

  const orgId = access.organizationId;
  const { createApp } = await import("../backend/src/app");
  const { createLocalAdminRouter } = await import("../backend/src/localAdmin");
  const app = createApp(
    {
      postgres: async () => {},
      redis: async () => {},
      storage: async () => {},
    },
    pino({ level: "silent" }),
    origin,
    createLocalAdminRouter(origin, () => access),
  );

  // Login Council/Admin (account 0) & restricted observer (account 4)
  const loginAccount = async (idx: number) => {
    const agent = request.agent(app);
    const login = await agent
      .post(`${base}/demo/login`)
      .set("Origin", origin)
      .send({ accountId: access.accounts[idx].id })
      .expect(200);
    await agent
      .post(`${base}/demo/step-up`)
      .set("Origin", origin)
      .set("X-Admin-Csrf", login.body.csrfToken)
      .send({})
      .expect(200);
    return { agent, csrf: login.body.csrfToken as string, acc: access.accounts[idx] };
  };
  const admin = await loginAccount(0);
  const outsider = await loginAccount(4);

  // Seed deterministic segmentation attributes on two members (small-audience 2-member test!)
  const memberA = access.accounts[2].memberId;
  const memberB = access.accounts[3].memberId;
  const unitA = access.accounts[2].unitId;
  const unitB = access.accounts[3].unitId;
  const fakeDocHash = (tag: string) =>
    createHash("sha256").update(`seg-doc-${tag}`).digest("hex");

  await owner.query("BEGIN");
  // memberA: biometric_verified, sod_csca_verified=true, phone=yes, region=GE-TB, 1 active device, 25 points, 1 verified task, 1 named vote
  await owner.query(
    `INSERT INTO ertad.member_identity_proofs
       (member_id, person_uniqueness_hash, assurance_level, citizenship_country, sod_csca_verified, verified_at)
     VALUES ($1, $2, 'biometric_verified', 'GE', true, clock_timestamp())
     ON CONFLICT (member_id) DO UPDATE
       SET assurance_level = 'biometric_verified', sod_csca_verified = true, citizenship_country = 'GE'`,
    [memberA, fakeDocHash("a")],
  );
  await owner.query(
    `INSERT INTO ertad.member_contact_profiles (member_id, phone_cipher, phone_hint, region_code)
     VALUES ($1, $2, '+9955***01', 'GE-TB')
     ON CONFLICT (member_id) DO UPDATE
       SET phone_cipher = EXCLUDED.phone_cipher, phone_hint = EXCLUDED.phone_hint, region_code = 'GE-TB'`,
    [memberA, encryptSensitiveValue("+995599000001")],
  );
  await owner.query(
    `INSERT INTO ertad.mobile_device_bindings
       (member_id, device_id, platform, app_id, key_id_hash, attestation_verdict, status)
     VALUES ($1, 'seg-device-0001', 'android', 'ge.ertad.mobile', $2, 'strong', 'active')`,
    [memberA, fakeDocHash("dev-a")],
  );

  // Insert verified work assignment for memberA
  const workId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.work_items
         (organization_id, unit_id, creator_id, title, description, role_label, priority, capacity, deadline, status, scope_path)
       VALUES ($1, $2, $3, 'Seg Task', 'Segmentation test task', 'Member', 'normal', 2, now() + interval '7 days', 'open', ertad.unit_path($1, $2))
       RETURNING id`,
      [orgId, unitA, access.accounts[0].memberId],
    )
  ).rows[0].id;
  await owner.query(
    `INSERT INTO ertad.work_assignments (organization_id, work_id, user_id, status, progress)
     VALUES ($1, $2, $3, 'verified', 100)`,
    [orgId, workId, memberA],
  );

  // memberB: unverified, no phone, region=GE-KA, 1 named vote
  await owner.query(
    `INSERT INTO ertad.member_contact_profiles (member_id, phone_cipher, phone_hint, region_code)
     VALUES ($1, NULL, '', 'GE-KA')
     ON CONFLICT (member_id) DO UPDATE
       SET phone_cipher = NULL, phone_hint = '', region_code = 'GE-KA'`,
    [memberB],
  );
  const decisionId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.decisions
         (organization_id, unit_id, creator_id, title, description, options, privacy, quorum, closes_at, status, scope_path)
       VALUES ($1, $2, $3, 'Seg Poll', 'Segmentation test poll', ARRAY['Yes','No'], 'named', 1, now() + interval '7 days', 'open', ertad.unit_path($1, $2))
       RETURNING id`,
      [orgId, unitB, access.accounts[0].memberId],
    )
  ).rows[0].id;
  const mbMembership = (
    await owner.query<{ id: string }>(
      `SELECT id FROM ertad.memberships WHERE organization_id = $1 AND user_id = $2 LIMIT 1`,
      [orgId, memberB],
    )
  ).rows[0].id;
  await owner.query(
    `INSERT INTO ertad.decision_electorate (organization_id, decision_id, user_id, membership_id)
     VALUES ($1, $2, $3, $4)`,
    [orgId, decisionId, memberB, mbMembership],
  );
  await owner.query(
    `INSERT INTO ertad.decision_named_votes (organization_id, decision_id, user_id, choice)
     VALUES ($1, $2, $3, 0)`,
    [orgId, decisionId, memberB],
  );

  // Move memberB joined date earlier for joinedAfter/joinedBefore assertions
  await owner.query(
    `UPDATE ertad.memberships SET valid_from = '2025-01-15T00:00:00Z' WHERE organization_id = $1 AND user_id = $2`,
    [orgId, memberB],
  );
  await owner.query(
    `UPDATE ertad.memberships SET valid_from = '2026-06-01T00:00:00Z' WHERE organization_id = $1 AND user_id = $2`,
    [orgId, memberA],
  );
  await owner.query("COMMIT");

  // 1. Small-audience AND vs OR filtering (zero k>=10 hiding)
  const andZero = await admin.agent
    .get(`${base}/members/list`)
    .query({
      organizationId: orgId,
      status: "all",
      matchMode: "all",
      regionCode: "GE-TB",
      minVotes: 1,
    })
    .expect(200);
  assert.equal(andZero.body.serverSegmented, true);
  assert.equal(
    andZero.body.total,
    0,
    `Expected 0, got items=${JSON.stringify(andZero.body.items)}`,
  );
  console.log("PASS 1. AND mode returns exact 0 with zero k>=10 suppression");

  const orTwo = await admin.agent
    .get(`${base}/members/list`)
    .query({
      organizationId: orgId,
      status: "all",
      matchMode: "any",
      regionCode: "GE-TB",
      minVotes: 1,
      sortBy: "votes",
      sortDir: "desc",
    })
    .expect(200);
  assert.equal(orTwo.body.total, 2);
  assert.equal(orTwo.body.filteredVerifiedTotal, 1);
  assert.equal(orTwo.body.items[0].id, memberB);
  assert.equal(orTwo.body.items[0].engagement.votesCount, 1);
  assert.equal(orTwo.body.items[1].id, memberA);
  assert.equal(orTwo.body.items[1].verificationStatus.hasPhone, true);
  assert.equal(orTwo.body.items[1].verificationStatus.regionCode, "GE-TB");
  console.log("PASS 2. OR mode matches exactly 2 members and sorts by votes desc");

  // 2. Single-member exact filter + joinedAfter + tasks sort + pagination
  const onePhone = await admin.agent
    .get(`${base}/members/list`)
    .query({
      organizationId: orgId,
      status: "all",
      hasPhone: "yes",
      sodCsca: "yes",
      hasDevice: "yes",
      minVerifiedTasks: 1,
      joinedAfter: "2026-05-01",
    })
    .expect(200);
  assert.equal(onePhone.body.total, 1);
  assert.equal(onePhone.body.items[0].id, memberA);
  assert.equal(onePhone.body.items[0].engagement.verifiedTasksCount, 1);
  console.log("PASS 3. Exact 1-member multi-criteria filter (phone+SOD+device+tasks+date)");

  const page1 = await admin.agent
    .get(`${base}/members/list`)
    .query({
      organizationId: orgId,
      status: "all",
      sortBy: "tasks",
      sortDir: "desc",
      pageSize: 1,
      page: 1,
    })
    .expect(200);
  assert.equal(page1.body.items.length, 1);
  assert.equal(page1.body.items[0].id, memberA);
  assert.equal(page1.body.pageSize, 1);
  console.log("PASS 4. Server-side sort by verified tasks desc + deterministic pageSize=1");

  // 3. Export endpoint returns matched set without phone PII
  const exported = await admin.agent
    .get(`${base}/members/export`)
    .query({
      organizationId: orgId,
      status: "all",
      matchMode: "any",
      regionCode: "GE-TB",
      minVotes: 1,
      search: "",
    })
    .expect(200);
  assert.equal(exported.body.total, 2);
  assert.equal(exported.body.truncated, false);
  assert.equal(exported.body.items.length, 2);
  assert.ok(!JSON.stringify(exported.body).includes("599000001"));
  console.log("PASS 5. Export returns full matched set with zero phone PII");

  // 4. Saved segments CRUD + unauthorized/cross-org isolation
  const createdSeg = await admin.agent
    .post(`${base}/members/segments`)
    .set("Origin", origin)
    .set("X-Admin-Csrf", admin.csrf)
    .send({
      organizationId: orgId,
      name: "Tbilisi Verified",
      definition: { regionCode: "GE-TB", matchMode: "all" },
    })
    .expect(200);
  assert.ok(createdSeg.body.id);

  const listSegs = await admin.agent
    .get(`${base}/members/segments`)
    .query({ organizationId: orgId })
    .expect(200);
  assert.equal(listSegs.body.items.length, 1);
  assert.equal(listSegs.body.items[0].name, "Tbilisi Verified");

  // Outsider cannot read or delete admin's segment
  await outsider.agent
    .delete(`${base}/members/segments/${createdSeg.body.id}`)
    .set("Origin", origin)
    .set("X-Admin-Csrf", outsider.csrf)
    .query({ organizationId: orgId })
    .expect(403);

  await admin.agent
    .delete(`${base}/members/segments/${createdSeg.body.id}`)
    .set("Origin", origin)
    .set("X-Admin-Csrf", admin.csrf)
    .query({ organizationId: orgId })
    .expect(200);

  const emptySegs = await admin.agent
    .get(`${base}/members/segments`)
    .query({ organizationId: orgId })
    .expect(200);
  assert.equal(emptySegs.body.items.length, 0);
  console.log("PASS 6. Saved segments CRUD & owner/scope 403 isolation");

  // 5. Verify audit log recorded events without search terms or PII
  const secretTerm = "SECRET-SYNTHETIC-QUERY-99";
  await admin.agent
    .get(`${base}/members/list`)
    .query({ organizationId: orgId, search: secretTerm })
    .expect(200);

  const audits = await owner.query<{ action: string; payload: string }>(
    `SELECT event_type AS action, payload::text AS payload
       FROM ertad.audit_log
      WHERE event_type IN ('MEMBER_DIRECTORY_READ', 'MEMBER_SEGMENT_SAVED', 'MEMBER_SEGMENT_DELETED')`,
  );
  const actions = new Set(audits.rows.map((r) => r.action));
  assert.ok(actions.has("MEMBER_DIRECTORY_READ"));
  assert.ok(actions.has("MEMBER_SEGMENT_SAVED"));
  assert.ok(actions.has("MEMBER_SEGMENT_DELETED"));
  for (const r of audits.rows) {
    assert.ok(!r.payload.includes(secretTerm));
    assert.ok(!r.payload.includes("599000001"));
  }
  console.log("PASS 7. Audit trail records read/save/delete with zero search terms or PII");

  // 6. Verify 0 functions reference legacy global advisory lock 752991884322001
  const lockCheck = await owner.query<{ c: number }>(
    `SELECT count(*)::int AS c FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='ertad' AND p.prosrc LIKE '%752991884322001%'`,
  );
  assert.equal(lockCheck.rows[0].c, 0);
  console.log("PASS 8. Zero functions reference legacy global advisory lock 752991884322001");

  console.log("ALL PASSED: 8 member segmentation checks");
} finally {
  if (close) await close().catch(() => {});
  if (connected) await owner.end().catch(() => {});
  if (created) await control.query(`DROP DATABASE IF EXISTS ${database}`).catch(() => {});
  await control.end().catch(() => {});
}
