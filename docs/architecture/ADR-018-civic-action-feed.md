# ADR-018: ERTAD Civic Stream (Civic Action Feed & Pure Messenger Separation)

- **Status:** Accepted (2026-12-15)
- **Scope:** Mobile (`Home` Civic Feed vs. `Messages` Messenger), Backend (`communication/feed`, Migration `0098`), Web Admin (`/feed` moderation & publishing)
- **Supersedes / Refines:** Operational interpretation of `directives/design-system.md` bullet 4 ("No sixth primary tab, emoji navigation icons, or engagement feed" on V1 Status).

## 1. Context & Product Problem

Previously, `HomeTabScreen` served primarily as a static summary dashboard with counters and quick links, while operational group chats, private direct messages, and announcements lived inside `MessagesTabScreen`. Users expect a familiar, engaging civic home stream (comparable to X/Threads text-first clarity combined with Instagram-grade media cleanliness) directly on `Home`, while keeping `Messages` strictly as a focused Messenger (private DMs + group/task operational chats).

At the same time, generic social networks optimize for outrage, infinite scrolling, unverified bot activity, and uncontained sharing — patterns that conflict with ERTAD's security, anonymity, and territorial invariants (`I1–I18`).

## 2. Decision

Adopt the **ERTAD Civic Stream** architecture while preserving all V1 core invariants:

1. **5-Tab Navigation Preserved (`Status / Messages / Home / Tasks / Polls`):**
   - **Home (Central Tab):** Hosts the unified, audience-scoped **Civic Action Feed** combining four card kinds (`post | poll | task | event`), a compact verified composer, `for_you` vs `latest` toggle, scope chips (`all | my_unit | official | action | saved`), bookmarks, emoji reactions (`heart | like | confirm | eyes | celebrate`), threaded comments, official acknowledgement (`ack`), and scope-safe sharing.
   - **Messages:** Dedicated purely to 1:1 / multi-peer Private DMs, Operational Group/Task Chats, and System notices, plus receiving shared Feed cards.
   - **Status:** Unchanged (Activity, Qualifications, Permitted Membership only — no V2 gamification/XP).

2. **Territorial, Tenant & Zero-Trust Boundaries (`I1–I18`):**
   - All feed tables carry `organization_id` with composite foreign keys, strict `REVOKE ALL` from `PUBLIC` and `ertad_app`, and `SECURITY DEFINER` PL/pgSQL entrypoints (`ertad.feed_command`) locked via `ertad.org_scoped_lock(org, 'feed')`.
   - **Territorial Scoping:** `unit_only` member posts require `channel.post` and are readable only by members of that unit; `unit_and_descendants` / `official` / `publicShareable` posts require `channel.manage` and flow downward to active descendant units.
   - **Zero-Trust Biometric Gate:** Feed writes (`create_post`, `edit_post`, `comment`, `react`, `bookmark`, `ack`, `report`, inline vote/work writes) require `biometric_verified` assurance (`requireBiometricAssurance`) and respect active `channel_restrictions`.
   - **Scope-Safe Sharing:** Quoting a `unit_only` post is blocked (`403`) if targeting a different unit or wider `unit_and_descendants` audience. Sending cards to Messenger respects `channel_allowed` / `direct-block`. External sharing links are allowed only when an authorized manager explicitly marks an official post `publicShareable = true`.
   - **Media Privacy:** Uploaded post photos pass through isolated `attachmentNormalizer` (`sharp` EXIF/GPS strip → PNG, max 5 MB) into private S3/MinIO storage (`feed-files/${org}/${id}.bin`).
   - **15-Minute Transparent Edit Window:** Authors can edit post text/tags only within 15 minutes of creation (`editedAt` badge preserved), preventing bait-and-switch editing after endorsements accumulate.

3. **Non-Addictive Ranking & Ballot Secrecy:**
   - **Secret Ballot & DM Isolation:** Voting choices, receipts, and private DM text are **never** used for ranking or affinity scoring.
   - **Civic Ranking Engine (`for_you`):** Ranks items strictly within the user's permitted audience using transparent signals: comments, reactions, actions/reposts, unique views, time decay `(ageHours + 2)^1.5`, official authority boost, local unit boost, uncompleted action/deadline urgency (which clears as soon as the member votes/applies), seen-item demotion (unless new comments arrive), lightweight public tag affinity, max 2 pinned cards per scope, and max 2 consecutive items from the same author.
   - **Caught-Up Boundary (`Anti-Doomscroll`):** After fresh 48-hour items finish, an explicit `caughtUpAfterId` boundary signals the archive cutoff.
   - **Anti-Fatigue Notifications:** Push alerts prioritize official/pinned announcements, 4-hour unvoted poll reminders, and direct comment replies/mentions, while post reaction/comment activity batches into digests honoring Quiet Hours (`22:00–09:00`) and the user's `feed_mode` (`important_only | all | off`).

## 3. Consequences

- Members get a modern X/Threads + Civic Action Home feed that drives real participation in polls, tasks, and local discussions while protecting ballot secrecy, location privacy (EXIF strip), and organizational boundaries.
- Backend Migration `0098` adds dedicated feed tables (`feed_posts`, `feed_attachments`, `feed_comments`, `feed_reactions`, `feed_bookmarks`, `feed_acks`, `feed_impressions`, `feed_reports`, `feed_receipts`) without overloading operational chat logs (`channel_messages`).
