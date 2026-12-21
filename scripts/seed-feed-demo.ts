import { loadEnvFile } from "node:process";
import pg from "pg";

loadEnvFile(".env");
delete process.env.HTTP_PROXY;
delete process.env.HTTPS_PROXY;
delete process.env.http_proxy;
delete process.env.https_proxy;

const port = Number(process.env.ERTAD_POSTGRES_PORT ?? 15432);
const client = new pg.Client({
  host: "127.0.0.1",
  port,
  user: "ertad_owner",
  password: process.env.POSTGRES_PASSWORD,
  database: "ertad",
});

await client.connect();
try {
  const orgs = await client.query<{ id: string; name: string }>(
    `SELECT id, name FROM ertad.organizations WHERE status = 'active' ORDER BY name`,
  );

  for (const org of orgs.rows) {
    const unitsRes = await client.query<{ id: string; parent_id: string | null; name: string }>(
      `SELECT id, parent_id, name
       FROM ertad.units
       WHERE organization_id = $1 AND status = 'active'
       ORDER BY (parent_id IS NULL) DESC, name ASC`,
      [org.id],
    );
    if (unitsRes.rows.length === 0) continue;

    const rootUnit = unitsRes.rows.find((u) => u.parent_id === null) ?? unitsRes.rows[0];
    const localUnit =
      unitsRes.rows.find((u) => u.name.includes("ჯგუფი A") || u.name.includes("საბურთალო")) ??
      unitsRes.rows.find((u) => u.parent_id !== null) ??
      rootUnit;

    const membersRes = await client.query<{ user_id: string; unit_id: string; pos_name: string }>(
      `SELECT m.user_id, m.unit_id, p.name AS pos_name
       FROM ertad.memberships m
       JOIN ertad.positions p ON p.organization_id = m.organization_id AND p.id = m.position_id
       WHERE m.organization_id = $1
         AND m.status = 'active'
       ORDER BY m.valid_from ASC`,
      [org.id],
    );
    if (membersRes.rows.length === 0) continue;

    const manager =
      membersRes.rows.find((m) => m.pos_name.includes("მენეჯერი") || m.pos_name.includes("საბჭო")) ??
      membersRes.rows[0];
    const member1 =
      membersRes.rows.find((m) => m.unit_id === localUnit.id && m.user_id !== manager.user_id) ??
      membersRes.rows.find((m) => m.unit_id === localUnit.id) ??
      membersRes.rows[0];
    const member2 =
      membersRes.rows.find((m) => m.user_id !== member1.user_id && m.user_id !== manager.user_id) ??
      member1;

    const officialMarker = "საორგანიზაციო შეხვედრა და უბნების კოორდინაცია";
    const existingOfficial = await client.query<{ id: string }>(
      `SELECT id FROM ertad.feed_posts
       WHERE organization_id = $1 AND NOT removed AND body LIKE $2
       LIMIT 1`,
      [org.id, `${officialMarker}%`],
    );

    await client.query("BEGIN");
    try {
      let officialId = existingOfficial.rows[0]?.id;
      if (!officialId) {
        await client.query(
          `UPDATE ertad.feed_posts SET is_pinned = false
           WHERE organization_id = $1 AND unit_id = $2 AND audience_scope = 'unit_and_descendants' AND is_pinned`,
          [org.id, rootUnit.id],
        );
        officialId = (
          await client.query<{ id: string }>(
            `INSERT INTO ertad.feed_posts (
               organization_id, unit_id, scope_path, author_id, audience_scope,
               post_kind, body, tags, is_pinned, public_shareable, created_at
             ) VALUES (
               $1, $2, ertad.unit_path($1, $2), $3, 'unit_and_descendants',
               'official', $4, $5, true, true, clock_timestamp() - interval '25 minutes'
             ) RETURNING id`,
            [
              org.id,
              rootUnit.id,
              manager.user_id,
              `${officialMarker}: შაბათს, 19:00 საათზე ვათანხმებთ უბნების მორიგეობას, სამოქმედო პრიორიტეტებსა და მომავალი კვირის კენჭისყრას. გთხოვთ დაადასტუროთ გაცნობა.`,
              ["შეკრება", "გეგმა"],
            ],
          )
        ).rows[0].id;

        for (const uid of new Set([manager.user_id, member1.user_id])) {
          await client.query(
            `INSERT INTO ertad.feed_acks (organization_id, post_id, user_id)
             VALUES ($1, $2, $3) ON CONFLICT DO NOTHING`,
            [org.id, officialId, uid],
          );
        }
        for (const [uid, emoji] of [
          [member1.user_id, "heart"],
          [member1.user_id, "confirm"],
          [member2.user_id, "heart"],
        ] as const) {
          await client.query(
            `INSERT INTO ertad.feed_reactions (organization_id, post_id, user_id, emoji)
             VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
            [org.id, officialId, uid, emoji],
          );
        }

        const parentCommentId = (
          await client.query<{ id: string }>(
            `INSERT INTO ertad.feed_comments (
               organization_id, post_id, author_id, body, created_at
             ) VALUES ($1, $2, $3, $4, clock_timestamp() - interval '15 minutes')
             RETURNING id`,
            [org.id, officialId, member1.user_id, "ვერთვები, უბნის მოხალისეების სიასაც მოვიტან."],
          )
        ).rows[0].id;

        await client.query(
          `INSERT INTO ertad.feed_comments (
             organization_id, post_id, author_id, parent_comment_id, body, created_at
           ) VALUES ($1, $2, $3, $4, $5, clock_timestamp() - interval '10 minutes')`,
          [org.id, officialId, member2.user_id, parentCommentId, "შესანიშნავია, 18:45-ზე ადგილზე ვიქნები."],
        );
      }

      const initiativeMarker = "უბნის სკვერის განათებისა და სკამების შეკეთების ინიციატივა";
      const existingInit = await client.query<{ id: string }>(
        `SELECT id FROM ertad.feed_posts
         WHERE organization_id = $1 AND NOT removed AND body LIKE $2
         LIMIT 1`,
        [org.id, `${initiativeMarker}%`],
      );
      if (existingInit.rowCount === 0) {
        const initId = (
          await client.query<{ id: string }>(
            `INSERT INTO ertad.feed_posts (
               organization_id, unit_id, scope_path, author_id, audience_scope,
               post_kind, body, tags, created_at
             ) VALUES (
               $1, $2, ertad.unit_path($1, $2), $3, 'unit_only',
               'member', $4, $5, clock_timestamp() - interval '45 minutes'
             ) RETURNING id`,
            [
              org.id,
              localUnit.id,
              member1.user_id,
              `${initiativeMarker} — მეზობლების 7 მოთხოვნა შეგროვდა. თუ ჯგუფი დაუჭერს მხარს, გადავიტანოთ ოფიციალურ კენჭისყრაზე.`,
              ["უბანი", "ინიციატივა"],
            ],
          )
        ).rows[0].id;

        for (const [uid, emoji] of [
          [member1.user_id, "heart"],
          [member2.user_id, "celebrate"],
        ] as const) {
          await client.query(
            `INSERT INTO ertad.feed_reactions (organization_id, post_id, user_id, emoji)
             VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
            [org.id, initId, uid, emoji],
          );
        }

        await client.query(
          `INSERT INTO ertad.feed_comments (
             organization_id, post_id, author_id, body, created_at
           ) VALUES ($1, $2, $3, $4, clock_timestamp() - interval '20 minutes')`,
          [org.id, initId, member2.user_id, "სრული მხარდაჭერა, აუცილებელია ამ კვირაშივე დაწყება."],
        );
      }

      const quoteMarker = "ჩვენი ჯგუფიდან უკვე 4 წევრი მოდის შეხვედრაზე";
      const existingQuote = await client.query<{ id: string }>(
        `SELECT id FROM ertad.feed_posts
         WHERE organization_id = $1 AND NOT removed AND body LIKE $2
         LIMIT 1`,
        [org.id, `${quoteMarker}%`],
      );
      if (existingQuote.rowCount === 0) {
        const quoteId = (
          await client.query<{ id: string }>(
            `INSERT INTO ertad.feed_posts (
               organization_id, unit_id, scope_path, author_id, audience_scope,
               post_kind, body, tags, quoted_post_id, created_at
             ) VALUES (
               $1, $2, ertad.unit_path($1, $2), $3, 'unit_only',
               'quote', $4, $5, $6, clock_timestamp() - interval '8 minutes'
             ) RETURNING id`,
            [
              org.id,
              localUnit.id,
              member2.user_id,
              `${quoteMarker} — შეგიძლიათ ტრანსპორტზე აქვე დაგვიკავშირდეთ.`,
              ["ტრანსპორტი"],
              officialId,
            ],
          )
        ).rows[0].id;

        await client.query(
          `INSERT INTO ertad.feed_reactions (organization_id, post_id, user_id, emoji)
           VALUES ($1, $2, $3, 'heart') ON CONFLICT DO NOTHING`,
          [org.id, quoteId, member1.user_id],
        );
      }

      // Ensure at least 1 active open anonymous poll exists so Home Feed showcases inline voting too
      const openPoll = await client.query<{ id: string }>(
        `SELECT id FROM ertad.decisions
         WHERE organization_id = $1 AND status = 'open' AND closes_at > clock_timestamp()
         LIMIT 1`,
        [org.id],
      );
      if (openPoll.rowCount === 0) {
        const decId = (
          await client.query<{ id: string }>(
            `INSERT INTO ertad.decisions (
               organization_id, unit_id, scope_path, title, description, options,
               privacy, quorum, status, creator_id, closes_at, anonymous_min_electorate
             ) VALUES (
               $1, $2, ertad.unit_path($1, $2),
               'უბნის შეხვედრის დღე',
               'აირჩიეთ თქვენთვის ყველაზე მოსახერხებელი დრო სამოქალაქო შეკრებისთვის',
               ARRAY['შაბათი 19:00', 'კვირა 17:00'],
               'anonymous', 1, 'open', $3,
               clock_timestamp() + interval '5 days', 2
             ) RETURNING id`,
            [org.id, localUnit.id, manager.user_id],
          )
        ).rows[0].id;

        await client.query(
          `INSERT INTO ertad.decision_electorate (organization_id, decision_id, user_id, membership_id)
           SELECT m.organization_id, $2, m.user_id, m.id
           FROM ertad.memberships m
           WHERE m.organization_id = $1
             AND m.unit_id = $3
             AND m.status = 'active'
           ON CONFLICT DO NOTHING`,
          [org.id, decId, localUnit.id],
        );
      }

      await client.query("COMMIT");
      console.log(`SEEDED feed demo data for org "${org.name}" (${org.id})`);
    } catch (err) {
      await client.query("ROLLBACK").catch(() => {});
      throw err;
    }
  }
} finally {
  await client.end();
}
