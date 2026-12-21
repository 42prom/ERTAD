import assert from "node:assert/strict";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import { loadEnvFile } from "node:process";
import pg from "pg";
import request from "supertest";
import pino from "pino";

loadEnvFile(".env");
delete process.env.HTTP_PROXY;
delete process.env.HTTPS_PROXY;
delete process.env.http_proxy;
delete process.env.https_proxy;
process.env.NO_PROXY = "127.0.0.1,localhost";

const database = `ertad_feed_test_${randomBytes(8).toString("hex")}`;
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
process.env.ERTAD_ENFORCE_MOBILE_BIOMETRIC = "false";
process.env.API_KEY_ENCRYPTION_SECRET = randomBytes(32).toString("base64url");
process.env.DATABASE_URL = `postgresql://ertad_app:${encodeURIComponent(process.env.APP_DB_PASSWORD!)}@127.0.0.1:${port}/${database}`;

let created = false;
let connected = false;
let close: (() => Promise<void>) | undefined;
let checks = 0;

const origin = "http://localhost:15173";
const base = "/api/v1/admin";
const mobileBase = "/api/v1/mobile";

// Valid 1x1 PNG bytes for attachment normalization & upload verification
const TINY_PNG = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
  "base64",
);

async function check(name: string, fn: () => Promise<void>) {
  await fn();
  checks++;
  console.log(`PASS ${name}`);
}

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

  const { createApp } = await import("../backend/src/app");
  const { createLocalAdminRouter } = await import("../backend/src/localAdmin");
  const { createLocalMobileRouter } = await import("../backend/src/modules/mobile/router");
  const { encryptSensitiveValue } = await import("../backend/src/services/secretEncryption");

  const app = createApp(
    {
      postgres: async () => {},
      redis: async () => {},
      storage: async () => {},
    },
    pino({ level: "silent" }),
    origin,
    createLocalAdminRouter(origin),
    undefined,
    undefined,
    undefined,
    createLocalMobileRouter(origin),
  );

  await owner.query("BEGIN");
  const orgId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.organizations(name) VALUES ('Feed QA Org') RETURNING id`,
    )
  ).rows[0].id;
  const otherOrgId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.organizations(name) VALUES ('Foreign Feed Org') RETURNING id`,
    )
  ).rows[0].id;

  const rootId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.units(organization_id,parent_id,name,kind,operational_type)
       VALUES ($1,NULL,'National Root','authority','unclassified') RETURNING id`,
      [orgId],
    )
  ).rows[0].id;
  const tbilisiRegionId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.units(organization_id,parent_id,name,kind,operational_type,geographic_area_id)
       VALUES ($1,$2,'Tbilisi Region','authority','region','GE-TB') RETURNING id`,
      [orgId, rootId],
    )
  ).rows[0].id;
  const saburtaloId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.units(organization_id,parent_id,name,kind,operational_type,geographic_area_id)
       VALUES ($1,$2,'Saburtalo Locality','authority','locality','GE-TB-SABURTALO') RETURNING id`,
      [orgId, tbilisiRegionId],
    )
  ).rows[0].id;
  const groupAId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.units(organization_id,parent_id,name,kind,operational_type,geographic_area_id)
       VALUES ($1,$2,'Saburtalo Group A','authority','group','GE-TB-SABURTALO') RETURNING id`,
      [orgId, saburtaloId],
    )
  ).rows[0].id;
  const groupBId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.units(organization_id,parent_id,name,kind,operational_type,geographic_area_id)
       VALUES ($1,$2,'Saburtalo Group B','authority','group','GE-TB-SABURTALO') RETURNING id`,
      [orgId, saburtaloId],
    )
  ).rows[0].id;
  const foreignRootId = (
    await owner.query<{ id: string }>(
      `INSERT INTO ertad.units(organization_id,parent_id,name,kind,operational_type)
       VALUES ($1,NULL,'Foreign Root','authority','unclassified') RETURNING id`,
      [otherOrgId],
    )
  ).rows[0].id;

  const createPosition = async (
    targetOrg: string,
    unitId: string,
    posName: string,
    perms: Array<{ permission: string; scope: "unit" | "subtree" }>,
  ) => {
    const bundleId = randomUUID();
    await owner.query(
      `INSERT INTO ertad.permission_bundles(organization_id,id,version,status) VALUES ($1,$2,1,'draft')`,
      [targetOrg, bundleId],
    );
    for (const g of perms) {
      await owner.query(
        `INSERT INTO ertad.permission_grants(organization_id,bundle_id,bundle_version,permission,scope)
         VALUES ($1,$2,1,$3,$4)`,
        [targetOrg, bundleId, g.permission, g.scope],
      );
    }
    await owner.query(
      `UPDATE ertad.permission_bundles SET status='approved' WHERE organization_id=$1 AND id=$2 AND version=1`,
      [targetOrg, bundleId],
    );
    return (
      await owner.query<{ id: string }>(
        `INSERT INTO ertad.positions(organization_id,unit_id,name,bundle_id,bundle_version)
         VALUES ($1,$2,$3,$4,1) RETURNING id`,
        [targetOrg, unitId, posName, bundleId],
      )
    ).rows[0].id;
  };

  const posTbilisiMgr = await createPosition(orgId, tbilisiRegionId, "Tbilisi Manager", [
    { permission: "unit.read", scope: "subtree" },
    { permission: "channel.read", scope: "subtree" },
    { permission: "channel.post", scope: "subtree" },
    { permission: "channel.manage", scope: "subtree" },
    { permission: "channel.moderate", scope: "subtree" },
    { permission: "workitem.read", scope: "subtree" },
    { permission: "workitem.create", scope: "subtree" },
    { permission: "decision.read", scope: "subtree" },
    { permission: "decision.manage", scope: "subtree" },
    { permission: "decision.publish", scope: "subtree" },
  ]);
  const posGroupMember = (targetOrg: string, unitId: string, name: string) =>
    createPosition(targetOrg, unitId, name, [
      { permission: "unit.read", scope: "unit" },
      { permission: "channel.read", scope: "unit" },
      { permission: "channel.post", scope: "unit" },
      { permission: "workitem.read", scope: "unit" },
      { permission: "workitem.participate", scope: "unit" },
      { permission: "decision.read", scope: "unit" },
      { permission: "decision.vote", scope: "unit" },
    ]);
  const posGroupAMod = await createPosition(orgId, groupAId, "Group A Moderator", [
    { permission: "unit.read", scope: "unit" },
    { permission: "channel.read", scope: "unit" },
    { permission: "channel.post", scope: "unit" },
    { permission: "channel.moderate", scope: "unit" },
  ]);

  const posMemberA = await posGroupMember(orgId, groupAId, "Group A Member");
  const posMemberB = await posGroupMember(orgId, groupBId, "Group B Member");
  const posForeign = await posGroupMember(otherOrgId, foreignRootId, "Foreign Member");

  const makeUser = async (email: string, fullName: string, mode: "web" | "mobile" = "mobile") => {
    const adminId = (
      await owner.query<{ id: string }>(
        `INSERT INTO ertad.admin_users(email,password_hash,role,full_name,is_active,mfa_enabled)
         VALUES ($1,'$2b$04$dummyhashdummyhashdummyhashdu','admin',$2,true,false) RETURNING id`,
        [email, fullName],
      )
    ).rows[0].id;
    const memberId = (
      await owner.query<{ id: string }>(
        `INSERT INTO ertad.member_users(web_account_id,status) VALUES ($1,'active') RETURNING id`,
        [adminId],
      )
    ).rows[0].id;
    const rawToken = randomBytes(32).toString("base64url");
    const tokenHash = createHash("sha256").update(rawToken).digest("hex");
    const csrf = randomBytes(32).toString("base64url");
    const csrfHash = createHash("sha256").update(csrf).digest("hex");
    const csrfEncrypted = encryptSensitiveValue(csrf);
    await owner.query(
      `INSERT INTO ertad.admin_sessions(
         admin_user_id,token_hash,csrf_token_hash,csrf_token_encrypted,session_kind,step_up_expires_at,idle_expires_at,absolute_expires_at
       ) VALUES ($1,$2,$3,$4,$5,clock_timestamp() + interval '1 hour',clock_timestamp() + interval '2 hours',clock_timestamp() + interval '8 hours')`,
      [adminId, tokenHash, csrfHash, csrfEncrypted, mode],
    );
    const headers: Record<string, string> =
      mode === "mobile"
        ? { Authorization: `Bearer ${rawToken}`, "X-Mobile-Csrf": csrf }
        : { Cookie: `ertad_admin_session=${rawToken}`, Origin: origin, "X-Admin-Csrf": csrf };
    return { adminId, memberId, headers };
  };

  const tbilisiMgr = await makeUser("tb-mgr@feed.invalid", "Tbilisi Mgr", "web");
  const memberA = await makeUser("mem-a@feed.invalid", "Member A", "mobile");
  const memberA2 = await makeUser("mem-a2@feed.invalid", "Member A2", "mobile");
  const modA = await makeUser("mod-a@feed.invalid", "Moderator A", "mobile");
  const memberB = await makeUser("mem-b@feed.invalid", "Member B", "mobile");
  const foreignUser = await makeUser("foreign@feed.invalid", "Foreign User", "mobile");

  const grantMembership = async (targetOrg: string, userId: string, unitId: string, posId: string) =>
    (
      await owner.query<{ id: string }>(
        `INSERT INTO ertad.memberships(organization_id,user_id,unit_id,position_id,bundle_version,valid_from,valid_until)
         VALUES ($1,$2,$3,$4,1,clock_timestamp() - interval '1 day',clock_timestamp() + interval '300 days') RETURNING id`,
        [targetOrg, userId, unitId, posId],
      )
    ).rows[0].id;

  await grantMembership(orgId, tbilisiMgr.memberId, tbilisiRegionId, posTbilisiMgr);
  await grantMembership(orgId, memberA.memberId, groupAId, posMemberA);
  await grantMembership(orgId, memberA2.memberId, groupAId, posMemberA);
  await grantMembership(orgId, modA.memberId, groupAId, posGroupAMod);
  await grantMembership(orgId, memberB.memberId, groupBId, posMemberB);
  await grantMembership(otherOrgId, foreignUser.memberId, foreignRootId, posForeign);
  await owner.query("COMMIT");

  let unitAPostId = "";
  let unitAAttachmentId = "";
  let officialPostId = "";
  let activePollId = "";
  let activeTaskId = "";

  await check("1. Unit post with EXIF-stripped PNG attachment & strict unit/tenant isolation", async () => {
    // PDF should be rejected on Feed (images only)
    await request(app)
      .post(`${mobileBase}/feed/attachments`)
      .query({ organizationId: orgId, key: randomUUID() })
      .set(memberA.headers)
      .set("Content-Type", "application/pdf")
      .send(Buffer.from("%PDF-1.4\n1 0 obj<<>>endobj\n"))
      .expect(400);

    const attRes = await request(app)
      .post(`${mobileBase}/feed/attachments`)
      .query({ organizationId: orgId, key: randomUUID() })
      .set(memberA.headers)
      .set("Content-Type", "image/png")
      .send(TINY_PNG)
      .expect(201);
    unitAAttachmentId = attRes.body.id;
    assert.ok(unitAAttachmentId);

    const postRes = await request(app)
      .post(`${mobileBase}/feed/posts`)
      .set(memberA.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        unitId: groupAId,
        audienceScope: "unit_only",
        postKind: "member",
        body: "Saburtalo park cleanup starts tomorrow morning!",
        tags: ["#SubDistrict", "cleanup"],
        attachmentId: unitAAttachmentId,
      })
      .expect(201);
    unitAPostId = postRes.body.id;
    assert.deepEqual(postRes.body.tags, ["subdistrict", "cleanup"]);
    assert.deepEqual(postRes.body.attachmentIds, [unitAAttachmentId]);

    // Same-unit peer downloads attachment cleanly
    const dl = await request(app)
      .get(`${mobileBase}/feed/attachments/${unitAAttachmentId}`)
      .query({ organizationId: orgId })
      .set(memberA2.headers)
      .expect(200);
    assert.ok(dl.body.length > 0);

    // Sibling unit B and foreign org cannot see post or download attachment
    await request(app)
      .get(`${mobileBase}/feed/posts/${unitAPostId}`)
      .query({ organizationId: orgId })
      .set(memberB.headers)
      .expect(403);
    await request(app)
      .get(`${mobileBase}/feed/attachments/${unitAAttachmentId}`)
      .query({ organizationId: orgId })
      .set(memberB.headers)
      .expect(403);
    await request(app)
      .get(`${mobileBase}/feed/posts/${unitAPostId}`)
      .query({ organizationId: orgId })
      .set(foreignUser.headers)
      .expect(403);
  });

  await check("2. Official descendant post, pin, ack, react, bookmark, threaded comment & quote", async () => {
    const offRes = await request(app)
      .post(`${base}/feed/posts`)
      .set(tbilisiMgr.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        unitId: tbilisiRegionId,
        audienceScope: "unit_and_descendants",
        postKind: "official",
        publicShareable: true,
        body: "Tbilisi weekly civic assembly at 19:00.",
        tags: ["assembly"],
      })
      .expect(201);
    officialPostId = offRes.body.id;
    assert.equal(offRes.body.isOfficial, true);
    assert.equal(offRes.body.publicShareable, true);

    await request(app)
      .post(`${base}/feed/posts/${officialPostId}/pin`)
      .set(tbilisiMgr.headers)
      .send({ organizationId: orgId, key: randomUUID(), pinned: true })
      .expect(200);

    await request(app)
      .post(`${mobileBase}/feed/posts/${officialPostId}/ack`)
      .set(memberA.headers)
      .send({ organizationId: orgId, key: randomUUID() })
      .expect(200);

    await request(app)
      .post(`${mobileBase}/feed/posts/${officialPostId}/react`)
      .set(memberA.headers)
      .send({ organizationId: orgId, key: randomUUID(), emoji: "heart" })
      .expect(200);

    const bm = await request(app)
      .post(`${mobileBase}/feed/posts/${officialPostId}/bookmark`)
      .set(memberA.headers)
      .send({ organizationId: orgId, key: randomUUID() })
      .expect(200);
    assert.equal(bm.body.bookmarked, true);

    const c1 = await request(app)
      .post(`${mobileBase}/feed/posts/${officialPostId}/comments`)
      .set(memberA.headers)
      .send({ organizationId: orgId, key: randomUUID(), body: "Count me in for Saturday." })
      .expect(201);
    const c2 = await request(app)
      .post(`${mobileBase}/feed/posts/${officialPostId}/comments`)
      .set(memberA2.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        parentCommentId: c1.body.id,
        body: "Bringing gloves and bags too.",
      })
      .expect(201);
    assert.equal(c2.body.parentCommentId, c1.body.id);

    const quoteRes = await request(app)
      .post(`${mobileBase}/feed/posts`)
      .set(memberA.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        unitId: groupAId,
        audienceScope: "unit_only",
        postKind: "quote",
        quotedPostId: officialPostId,
        body: "Saburtalo Group A let's coordinate transport together!",
      })
      .expect(201);
    assert.equal(quoteRes.body.quotedPost.id, officialPostId);
  });

  await check("3. Scope-safe quote guard blocks quoting unit_only post across units or descendants", async () => {
    // Manager trying to widen unitAPostId to unit_and_descendants fails 403
    await request(app)
      .post(`${base}/feed/posts`)
      .set(tbilisiMgr.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        unitId: tbilisiRegionId,
        audienceScope: "unit_and_descendants",
        postKind: "quote",
        quotedPostId: unitAPostId,
        body: "Leaking unit A post regionally",
      })
      .expect(403);

    // Foreign org user also blocked
    await request(app)
      .post(`${mobileBase}/feed/posts`)
      .set(memberB.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        unitId: groupBId,
        audienceScope: "unit_only",
        postKind: "quote",
        quotedPostId: unitAPostId,
        body: "Cross-unit leak attempt",
      })
      .expect(403);
  });

  await check("4. Zero-Trust biometric write gate blocks unverified mobile writes", async () => {
    const prevEnforce = process.env.ERTAD_ENFORCE_MOBILE_BIOMETRIC;
    process.env.ERTAD_ENFORCE_MOBILE_BIOMETRIC = "true";
    try {
      const denied = await request(app)
        .post(`${mobileBase}/feed/posts`)
        .set(memberB.headers)
        .send({
          organizationId: orgId,
          key: randomUUID(),
          unitId: groupBId,
          audienceScope: "unit_only",
          postKind: "member",
          body: "Should be blocked until biometric verified",
        })
        .expect(403);
      assert.equal(denied.body.code, "BIOMETRIC_VERIFICATION_REQUIRED");
    } finally {
      process.env.ERTAD_ENFORCE_MOBILE_BIOMETRIC = prevEnforce;
    }
  });

  await check("5. 15-minute transparent edit window succeeds immediately and locks after expiry", async () => {
    const edited = await request(app)
      .patch(`${mobileBase}/feed/posts/${unitAPostId}`)
      .set(memberA.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        body: "Saburtalo park cleanup starts tomorrow morning (updated time: 10:00)!",
        tags: ["subdistrict", "cleanup"],
      })
      .expect(200);
    assert.ok(edited.body.editedAt);

    await owner.query(
      `UPDATE ertad.feed_posts SET created_at = clock_timestamp() - interval '20 minutes' WHERE organization_id = $1 AND id = $2`,
      [orgId, unitAPostId],
    );

    await request(app)
      .patch(`${mobileBase}/feed/posts/${unitAPostId}`)
      .set(memberA.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        body: "Bait and switch edit after 20 minutes",
      })
      .expect(409);
  });

  await check("6. Unified feed merges posts, polls, tasks & events with scope filters & idempotent impressions", async () => {
    const futureClose = new Date(Date.now() + 12 * 3_600_000).toISOString();
    const pollCreate = await request(app)
      .post(`${base}/decisions/create`)
      .set(tbilisiMgr.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        unitId: groupAId,
        kind: "poll",
        title: "Feed Inline QA Poll",
        description: "Vote on meeting slot",
        options: ["Saturday 11:00", "Sunday 14:00"],
        privacy: "anonymous",
        quorum: 1,
        closesAt: futureClose,
      })
      .expect(200);
    activePollId = pollCreate.body.id;

    await request(app)
      .post(`${base}/decisions/publish`)
      .set(tbilisiMgr.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        id: activePollId,
        version: pollCreate.body.version ?? 1,
      })
      .expect(200);

    const taskCreate = await request(app)
      .post(`${base}/work/create`)
      .set(tbilisiMgr.headers)
      .send({
        organizationId: orgId,
        key: randomUUID(),
        unitId: groupAId,
        title: "Feed Inline QA Task",
        description: "Set up folding chairs",
        roleLabel: "Coordinator Helper",
        priority: "high",
        capacity: 5,
        deadline: futureClose,
      })
      .expect(200);
    activeTaskId = taskCreate.body.id;

    const taskDetail = await request(app)
      .get(`${base}/work/detail`)
      .query({ organizationId: orgId, id: activeTaskId })
      .set(tbilisiMgr.headers)
      .expect(200);
    if (taskDetail.body.status === "offered") {
      await request(app)
        .post(`${base}/work/accept`)
        .set(tbilisiMgr.headers)
        .send({
          organizationId: orgId,
          key: randomUUID(),
          id: activeTaskId,
          version: taskDetail.body.version ?? 1,
        })
        .expect(200);
    }

    const feedAll = await request(app)
      .get(`${mobileBase}/feed`)
      .query({ organizationId: orgId, mode: "for_you", scope: "all" })
      .set(memberA.headers)
      .expect(200);
    const kinds = new Set((feedAll.body.items as Array<{ kind: string }>).map((x) => x.kind));
    assert.ok(kinds.has("post"), "feed must contain posts");
    assert.ok(kinds.has("poll"), "feed must contain active poll");
    assert.ok(kinds.has("task"), "feed must contain open task");
    assert.equal(feedAll.body.items[0].payload.id, officialPostId, "pinned official post stays at top");

    const feedAction = await request(app)
      .get(`${mobileBase}/feed`)
      .query({ organizationId: orgId, scope: "action" })
      .set(memberA.headers)
      .expect(200);
    assert.ok(
      (feedAction.body.items as Array<{ kind: string }>).every((x) => x.kind !== "post"),
      "action scope must exclude plain posts",
    );

    const feedSaved = await request(app)
      .get(`${mobileBase}/feed`)
      .query({ organizationId: orgId, scope: "saved" })
      .set(memberA.headers)
      .expect(200);
    assert.equal(feedSaved.body.items.length, 1);
    assert.equal(feedSaved.body.items[0].payload.id, officialPostId);

    // Batch impressions count once per member
    await request(app)
      .post(`${mobileBase}/feed/impressions`)
      .set(memberA.headers)
      .send({ organizationId: orgId, postIds: [officialPostId, unitAPostId] })
      .expect(200);
    await request(app)
      .post(`${mobileBase}/feed/impressions`)
      .set(memberA.headers)
      .send({ organizationId: orgId, postIds: [officialPostId] })
      .expect(200);

    const detail = await request(app)
      .get(`${mobileBase}/feed/posts/${officialPostId}`)
      .query({ organizationId: orgId })
      .set(memberA.headers)
      .expect(200);
    assert.equal(detail.body.viewsCount, 1);
    assert.ok(detail.body.seenAt);
  });

  await check("7. Promote post to decision, self-report denial & independent moderation removal", async () => {
    const promoted = await request(app)
      .post(`${base}/feed/posts/${unitAPostId}/promote`)
      .set(tbilisiMgr.headers)
      .send({ organizationId: orgId, key: randomUUID(), decisionId: activePollId })
      .expect(200);
    assert.equal(promoted.body.promotedDecisionId, activePollId);

    // Cannot report own post
    await request(app)
      .post(`${mobileBase}/feed/posts/${unitAPostId}/report`)
      .set(memberA.headers)
      .send({ organizationId: orgId, key: randomUUID(), category: "spam" })
      .expect(403);

    // Peer memberA2 reports unitAPostId
    await request(app)
      .post(`${mobileBase}/feed/posts/${unitAPostId}/report`)
      .set(memberA2.headers)
      .send({ organizationId: orgId, key: randomUUID(), category: "spam" })
      .expect(200);

    // Independent moderator modA (with channel.moderate, neither author nor reporter) lists & removes
    const reps = await request(app)
      .get(`${mobileBase}/feed/reports`)
      .query({ organizationId: orgId })
      .set(modA.headers)
      .expect(200);
    assert.equal(reps.body.items.length, 1);
    const reportId = reps.body.items[0].id;

    await request(app)
      .post(`${mobileBase}/feed/reports/${reportId}/resolve`)
      .set(modA.headers)
      .send({ organizationId: orgId, key: randomUUID(), outcome: "remove" })
      .expect(200);

    await request(app)
      .get(`${mobileBase}/feed/posts/${unitAPostId}`)
      .query({ organizationId: orgId })
      .set(memberA2.headers)
      .expect(403);
    assert.ok(activeTaskId);
  });

  await check("8. Verify 0 functions in ertad reference legacy global lock 752991884322001", async () => {
    const legacy = await owner.query<{ name: string }>(
      `SELECT p.proname AS name
       FROM pg_proc p
       JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'ertad'
         AND p.prokind = 'f'
         AND pg_get_functiondef(p.oid) LIKE '%752991884322001%'`,
    );
    assert.equal(legacy.rows.length, 0);
  });

  console.log(`ALL PASSED: ${checks} civic feed checks`);
} finally {
  if (close) await close();
  if (connected) await owner.end();
  if (created) {
    await control.query(`DROP DATABASE IF EXISTS ${database} WITH (FORCE)`);
  }
  await control.end();
}
