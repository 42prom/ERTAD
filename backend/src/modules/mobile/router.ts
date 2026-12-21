import { randomBytes } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { Router, type NextFunction, type Request, type Response } from 'express';
import bcrypt from 'bcrypt';
import { z } from 'zod';
import { pool, retryDeadlockedTransaction } from '../../db/client';
import { createError, createErrorWithCode } from '../../middleware/errorHandler';
import {
  authenticateMobileBearerSession,
  createMobileBearerSession,
  revokeAdminSession,
  rotateMobileRefreshSession,
  verifyAdminCsrf,
} from '../../services/adminSession';
import { SecurityService } from '../../services/security';
import { createChannelRouter } from '../communication/channels';
import { createFeedRouter } from '../communication/feed';
import { createInboxRouter } from '../communication/inbox';
import { createRealtimeRouter } from '../communication/realtime';
import { createDecisionRouter } from '../decisions/polls';
import { createCollectiveRouter } from '../governance/collective';
import { createReviewRouter, ReviewError } from '../governance/reviews';
import { createWorkspaceRouter } from '../governance/workspace';
import { createInvitationsRouter } from '../identity/invitations';
import { createSelfAccountRouter } from '../identity/selfAccount';
import { createMemberDirectoryRouter } from '../organization/members';
import { createTerritoryRouter } from '../organization/territory';
import { createUnitRouter } from '../organization/units';
import { createEvidenceRouter } from '../work/evidence';
import { createMaterialFilesRouter } from '../work/materialFiles';
import { createWorkRouter } from '../work/tasks';
import { createAuthenticatedUserLimits, createLoginLimits } from '../security/securityLimits';
import {
  createMobileM4Router,
  mapM4Error,
  readGoogleOidcPublicConfig,
  verifyGoogleOidcToken,
} from './m4Auth';

const mobileDevCandidates = [
  fileURLToPath(new URL('../../../../.local/mobile-dev-access.json', import.meta.url)),
  fileURLToPath(new URL('../../.local/mobile-dev-access.json', import.meta.url)),
];

function resolveMobileDevFile(): string {
  return mobileDevCandidates.find((candidate) => existsSync(candidate)) ?? mobileDevCandidates[0];
}

export const mobileDevFile = resolveMobileDevFile();

export const mobileDevSchema = z
  .object({
    version: z.literal(1),
    organizationId: z.string().uuid(),
    personas: z
      .array(
        z
          .object({
            id: z.string().uuid(),
            memberId: z.string().uuid(),
            unitId: z.string().uuid(),
            unitName: z.string().min(1).max(120),
            email: z.string().email().endsWith('@mobile.ertad.local'),
            password: z.string().min(24).max(128),
            label: z.string().min(1).max(120),
            roleKind: z.enum(['member', 'group_manager']),
          })
          .strict()
      )
      .min(1)
      .max(10),
  })
  .strict();

export type MobileDevAccess = z.infer<typeof mobileDevSchema>;

const uuid = z.string().uuid();
const privacyQuerySchema = z.object({ organizationId: uuid }).strict();
const googleLoginSchema = z
  .object({
    idToken: z.string().min(16).max(8192),
    emailHint: z.string().trim().email().max(160).optional(),
  })
  .strict();
const privacyUpdateSchema = z
  .object({
    organizationId: uuid,
    disclosureMode: z.enum(['private_hidden', 'bucketed_k10', 'shared_context_opt_in']),
    displayName: z.string().trim().max(120).optional(),
  })
  .strict();

function defaultDevReader(): MobileDevAccess | null {
  try {
    return mobileDevSchema.parse(JSON.parse(readFileSync(resolveMobileDevFile(), 'utf8')));
  } catch {
    return null;
  }
}

function isLoopbackHostOrPeer(req: Request): boolean {
  const peer = req.socket.remoteAddress ?? '';
  return ['127.0.0.1', '::1', '::ffff:127.0.0.1'].includes(peer);
}

/** Authenticates Bearer mobile session and translates validated mobile CSRF for domain routers. */
function requireMobileBearer(req: Request, _res: Response, next: NextFunction): void {
  const header = req.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    next(createError('Authentication required', 401));
    return;
  }
  const rawToken = header.slice(7).trim();
  authenticateMobileBearerSession(rawToken)
    .then((identity) => {
      if (!identity) {
        next(createError('Invalid or expired session', 401));
        return;
      }
      if (!['GET', 'HEAD', 'OPTIONS'].includes(req.method.toUpperCase())) {
        const mobileCsrf = req.headers['x-mobile-csrf'];
        if (!verifyAdminCsrf(identity, mobileCsrf)) {
          next(createError('Invalid or missing mobile CSRF token', 403));
          return;
        }
        // Bridge verified CSRF proof for downstream shared domain sub-routers cleanly.
        req.headers['x-admin-csrf'] = String(mobileCsrf);
      }
      req.adminSession = identity;
      req.adminUser = {
        id: identity.id,
        email: identity.email,
        role: identity.role,
        fullName: identity.fullName,
      };
      next();
    })
    .catch(next);
}

export interface MobileRouterOptions {
  enableDevBridge?: boolean;
  devReader?: () => MobileDevAccess | null;
}

export function createMobileApiRouter(
  origin: string,
  options: MobileRouterOptions = {}
): Router {
  const isProd = process.env.NODE_ENV === 'production';
  const devEnabled = !isProd && (options.enableDevBridge ?? process.env.ERTAD_LOCAL_ADMIN === 'true');
  const devReader = options.devReader ?? defaultDevReader;

  const router = Router();

  router.use((_req, res, next) => {
    res.setHeader('Cache-Control', 'no-store');
    next();
  });

  if (devEnabled) {
    // Scoped development persona switcher (strictly excludes council/regional/platform accounts).
    router.get('/dev/personas', (req, res) => {
    if (!devEnabled || !isLoopbackHostOrPeer(req)) {
      res.status(404).json({ error: { code: 'NOT_FOUND' } });
      return;
    }
    const fixture = devReader();
    if (!fixture) {
      res.json({ enabled: false, personas: [] });
      return;
    }
    res.json({
      enabled: true,
      organizationId: fixture.organizationId,
      personas: fixture.personas.map(({ id, memberId, unitId, unitName, label, roleKind }) => ({
        id,
        memberId,
        unitId,
        unitName,
        label,
        roleKind,
      })),
    });
  });

  router.post('/dev/login', async (req, res, next) => {
    try {
      if (!devEnabled || !isLoopbackHostOrPeer(req)) {
        res.status(404).json({ error: { code: 'NOT_FOUND' } });
        return;
      }
      const parsed = z.object({ personaId: uuid }).strict().safeParse(req.body);
      if (!parsed.success) throw createError('Invalid request', 400);
      const fixture = devReader();
      const persona = fixture?.personas.find((p) => p.id === parsed.data.personaId);
      if (!fixture || !persona) throw createErrorWithCode('PERSONA_UNAVAILABLE', 'Access denied', 403);

      const userRow = (
        await pool.query(
          `SELECT a.id, a.email, a.password_hash, a.is_active, a.locked_until, mu.id AS member_id
             FROM admin_users a
             JOIN member_users mu ON mu.web_account_id = a.id
            WHERE a.id = $1
              AND a.email = $2
              AND mu.id = $3
              AND a.is_active = true
              AND mu.status = 'active'
              AND NOT ertad.web_account_held(a.id)
              AND NOT ertad.is_platform_account(a.id)
              AND EXISTS (
                SELECT 1 FROM memberships m
                JOIN organizations o ON o.id = m.organization_id
                WHERE m.user_id = mu.id
                  AND m.organization_id = $4
                  AND m.unit_id = $5
                  AND o.status = 'active'
                  AND m.status = 'active'
                  AND m.valid_from <= NOW()
                  AND (m.valid_until IS NULL OR m.valid_until > NOW())
              )`,
          [persona.id, persona.email, persona.memberId, fixture.organizationId, persona.unitId]
        )
      ).rows[0];

      if (!userRow || (userRow.locked_until && new Date(userRow.locked_until).getTime() > Date.now())) {
        throw createErrorWithCode('PERSONA_UNAVAILABLE', 'Access denied', 403);
      }

      const ok = await bcrypt.compare(persona.password, userRow.password_hash);
      if (!ok) throw createError('Invalid credentials', 401);

      const issued = await createMobileBearerSession(
        userRow.id,
        userRow.password_hash,
        userRow.email,
        'ERTAD Mobile Dev'
      );

      res.json({
        sessionToken: issued.sessionToken,
        csrfToken: issued.csrfToken,
        refreshToken: issued.refreshToken,
        accessExpiresInSeconds: issued.accessExpiresInSeconds,
        persona: {
          id: persona.id,
          memberId: persona.memberId,
          organizationId: fixture.organizationId,
          unitId: persona.unitId,
          unitName: persona.unitName,
          label: persona.label,
          roleKind: persona.roleKind,
        },
      });
    } catch (error) {
      next(error);
    }
    });
  } else {
    router.use('/dev', (_req, res) => {
      res.status(404).json({ error: { code: 'NOT_FOUND' } });
    });
  }

  // Public Google OIDC discovery & isolated Google sign-in (maps each Google `sub` to its own member)
  router.get('/m4/google/config', async (_req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store').json(await readGoogleOidcPublicConfig());
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/m4/google/login', createLoginLimits(), async (req, res, next) => {
    try {
      const parsed = googleLoginSchema.parse(req.body);
      const verified = await verifyGoogleOidcToken(parsed.idToken, parsed.emailHint);
      const placeholderHash = await bcrypt.hash(randomBytes(24).toString('base64url'), 12);
      const account = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{
          account: {
            userId: string;
            memberId: string;
            email: string;
            passwordHash: string;
            isNew: boolean;
          };
        }>('SELECT ertad.mobile_google_oidc_login($1, $2, $3, $4) AS account', [
          verified.googleSubHash,
          verified.emailHint,
          placeholderHash,
          verified.legacyGoogleSubHash ?? null,
        ]);
        return q.rows[0]?.account;
      });
      if (!account?.userId || !account?.passwordHash || !account?.email) {
        throw createError('Invalid credentials', 401);
      }
      const issued = await createMobileBearerSession(
        account.userId,
        account.passwordHash,
        account.email,
        'ERTAD Mobile Google'
      );
      res.json({
        sessionToken: issued.sessionToken,
        csrfToken: issued.csrfToken,
        refreshToken: issued.refreshToken,
        accessExpiresInSeconds: issued.accessExpiresInSeconds,
        isNew: Boolean(account.isNew),
        emailHint: verified.emailHint,
        memberId: account.memberId,
      });
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  // Single-use rotating mobile refresh token exchange.
  router.post('/auth/refresh', createLoginLimits(), async (req, res, next) => {
    try {
      const parsed = z
        .object({ refreshToken: z.string().min(32).max(128) })
        .strict()
        .safeParse(req.body);
      if (!parsed.success) {
        throw createErrorWithCode('INVALID_REFRESH_TOKEN', 'Invalid refresh token', 400);
      }
      const rotated = await rotateMobileRefreshSession(parsed.data.refreshToken);
      if (!rotated) {
        throw createErrorWithCode('INVALID_REFRESH_TOKEN', 'Invalid or expired refresh token', 401);
      }
      res.json(rotated);
    } catch (error) {
      next(error);
    }
  });

  // Protected member/group-manager mobile API surface
  router.use(requireMobileBearer);
  router.use(createAuthenticatedUserLimits());

  router.post('/logout', async (req, res, next) => {
    try {
      await revokeAdminSession(req.adminSession!.sessionId);
      res.json({ ok: true });
    } catch (error) {
      next(error);
    }
  });

  if (devEnabled) {
    router.post('/dev/logout', async (req, res, next) => {
      try {
        await revokeAdminSession(req.adminSession!.sessionId);
        res.json({ ok: true });
      } catch (error) {
        next(error);
      }
    });

    // Development-only step-up confirmation for testing 428 -> action flows without faking production auth.
    router.post('/dev/step-up', async (req, res, next) => {
      try {
        if (!isLoopbackHostOrPeer(req)) {
          res.status(404).json({ error: { code: 'NOT_FOUND' } });
          return;
        }
        const fixture = devReader();
        const persona = fixture?.personas.find((p) => p.id === req.adminUser?.id);
        if (!persona) throw createError('Forbidden', 403);
        await pool.query(
          "UPDATE admin_sessions SET step_up_expires_at = LEAST(absolute_expires_at, clock_timestamp() + interval '5 minutes') WHERE id = $1 AND revoked_at IS NULL",
          [req.adminSession!.sessionId]
        );
        res.json({ ok: true });
      } catch (error) {
        next(error);
      }
    });
  }

  // Member privacy disclosure & opt-in label management (migration 0070)
  router.get('/privacy', async (req, res, next) => {
    try {
      const parsed = privacyQuerySchema.safeParse(req.query);
      if (!parsed.success) throw new ReviewError(400, 'INVALID_REQUEST');
      const data = await retryDeadlockedTransaction(async (client) => {
        const resRow = (
          await client.query('SELECT ertad.member_privacy_command($1,$2,$3,$4,$5) AS r', [
            req.adminSession!.sessionId,
            req.adminSession!.sessionTokenHash,
            'get',
            parsed.data.organizationId,
            '{}',
          ])
        ).rows[0].r;
        return resRow.data;
      });
      res.json(data);
    } catch (error) {
      const code = (error as { code?: string }).code;
      if (code === '42501') return next(new ReviewError(403, 'ACCESS_DENIED'));
      next(error);
    }
  });

  router.post('/privacy/update', async (req, res, next) => {
    try {
      const parsed = privacyUpdateSchema.safeParse(req.body);
      if (!parsed.success) throw new ReviewError(400, 'INVALID_REQUEST');
      const data = await retryDeadlockedTransaction(async (client) => {
        await client.query('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
        const first = (
          await client.query('SELECT ertad.member_privacy_command($1,$2,$3,$4,$5) AS r', [
            req.adminSession!.sessionId,
            req.adminSession!.sessionTokenHash,
            'set',
            parsed.data.organizationId,
            JSON.stringify({
              disclosureMode: parsed.data.disclosureMode,
              ...(parsed.data.displayName !== undefined
                ? { displayName: parsed.data.displayName }
                : {}),
            }),
          ])
        ).rows[0].r;
        await SecurityService.logAuditEventInTransaction(
          client,
          'MEMBER_PRIVACY_UPDATED',
          first.audit
        );
        return (
          await client.query('SELECT ertad.member_privacy_command($1,$2,$3,$4,$5) AS r', [
            req.adminSession!.sessionId,
            req.adminSession!.sessionTokenHash,
            'get',
            parsed.data.organizationId,
            '{}',
          ])
        ).rows[0].r.data;
      });
      res.json(data);
    } catch (error) {
      const code = (error as { code?: string }).code;
      if (code === '42501') return next(new ReviewError(403, 'ACCESS_DENIED'));
      if (['22023', '22P02', '23514'].includes(code ?? '')) {
        return next(new ReviewError(400, 'INVALID_REQUEST'));
      }
      next(error);
    }
  });

  // Server-enforced Zero Trust biometric assurance gate (Migration 0078):
  // Withholds private/group chats, voting writes, and work/event mutations until
  // the member completes eID biometric verification (when policy requires it).
  const requireBiometricAssurance = (req: Request, res: Response, next: NextFunction): void => {
    if (
      process.env.NODE_ENV !== 'production' &&
      process.env.ERTAD_ENFORCE_MOBILE_BIOMETRIC === 'false'
    ) {
      next();
      return;
    }
    const session = req.adminSession;
    if (!session) {
      next(createError('Authentication required', 401));
      return;
    }
    retryDeadlockedTransaction(async (client) => {
      const q = await client.query<{ res: { allowed: boolean; reason?: string } }>(
        'SELECT ertad.mobile_biometric_gate_check($1, $2) AS res',
        [session.sessionId, session.sessionTokenHash]
      );
      return q.rows[0]?.res;
    })
      .then((gate) => {
        if (gate?.allowed) {
          next();
          return;
        }
        res.locals.logRoute = req.baseUrl || '/api/v1/mobile';
        const reason = gate?.reason ?? 'BIOMETRIC_VERIFICATION_REQUIRED';
        res.status(403).set('Cache-Control', 'no-store').json({
          error: { code: reason, message: 'Biometric verification required' },
          code: reason,
        });
      })
      .catch(next);
  };

  const requireBiometricOnWrite = (req: Request, res: Response, next: NextFunction): void => {
    if (['GET', 'HEAD', 'OPTIONS'].includes(req.method.toUpperCase())) {
      next();
      return;
    }
    requireBiometricAssurance(req, res, next);
  };

  // Reuse existing scoped ERTAD SQL-enforced domain sub-routers (never platform console)
  router.use('/workspace', createWorkspaceRouter());
  router.use('/decisions', requireBiometricOnWrite, createDecisionRouter());
  router.use('/work', requireBiometricOnWrite, createWorkRouter());
  router.use('/work-evidence', requireBiometricAssurance, createEvidenceRouter());
  router.use('/work-material-files', requireBiometricOnWrite, createMaterialFilesRouter());
  router.use('/collective', requireBiometricOnWrite, createCollectiveRouter());
  router.use('/channels', requireBiometricAssurance, createChannelRouter());
  router.use('/feed', requireBiometricOnWrite, createFeedRouter());
  router.use('/inbox', createInboxRouter());
  router.use('/invitations', requireBiometricOnWrite, createInvitationsRouter());
  router.use('/reviews', requireBiometricOnWrite, createReviewRouter());
  router.use('/territory', requireBiometricOnWrite, createTerritoryRouter());
  router.use('/units', requireBiometricOnWrite, createUnitRouter());
  router.use('/members', requireBiometricAssurance, createMemberDirectoryRouter());
  router.use('/account', createSelfAccountRouter([origin]));
  router.use('/stream', requireBiometricAssurance, createRealtimeRouter());
  router.use('/m4', createMobileM4Router());

  return router;
}

export function createLocalMobileRouter(
  origin: string,
  devReader: () => MobileDevAccess | null = defaultDevReader
): Router {
  if (process.env.NODE_ENV !== 'development' && process.env.NODE_ENV !== 'test') {
    throw new Error('Local mobile dev bridge is restricted to development/test environments');
  }
  return createMobileApiRouter(origin, {
    enableDevBridge: process.env.ERTAD_LOCAL_ADMIN === 'true',
    devReader,
  });
}

