import { Router } from 'express';
import { z } from 'zod';
import { retryDeadlockedTransaction } from '../../db/client';
import { decryptSensitiveValue } from '../../services/secretEncryption';
import { SecurityService } from '../../services/security';
import { requireAdmin } from '../../middleware/auth';
import { requireAdminCsrf } from '../../middleware/adminAuthorization';
import type { AdminSessionIdentity } from '../../services/adminSession';
import { ReviewError } from '../governance/reviews';

const uuid = z.string().uuid();
const page = z.coerce.number().int().min(1).max(1000).default(1);
const pageSize = z.coerce.number().int().min(1).max(100).default(25);
const tri = z.enum(['all', 'yes', 'no']).default('all');
const emptyToUndefined = (value: unknown) =>
  value === '' || value === null || value === undefined ? undefined : value;
const org = z.object({ organizationId: uuid });
const filterFields = {
  unitId: uuid.optional(),
  search: z.string().trim().max(120).default(''),
  role: z.string().trim().max(120).default(''),
  status: z
    .enum(['all', 'active', 'suspended', 'ended', 'expired', 'scheduled', 'inactive'])
    .default('active'),
  verification: z.enum(['all', 'verified', 'unverified']).default('all'),
  matchMode: z.enum(['all', 'any']).default('all'),
  sodCsca: tri,
  hasDevice: tri,
  hasGoogle: tri,
  hasWebAccount: tri,
  hasPhone: tri,
  regionCode: z.string().trim().regex(/^$|^GE-[A-Z0-9-]{2,30}$/).default(''),
  minPoints: z.preprocess(emptyToUndefined, z.coerce.number().finite().optional()),
  maxPoints: z.preprocess(emptyToUndefined, z.coerce.number().finite().optional()),
  minVerifiedTasks: z.preprocess(
    emptyToUndefined,
    z.coerce.number().int().min(0).max(1_000_000).optional()
  ),
  minVotes: z.preprocess(
    emptyToUndefined,
    z.coerce.number().int().min(0).max(1_000_000).optional()
  ),
  joinedAfter: z.string().trim().regex(/^$|^\d{4}-\d{2}-\d{2}$/).default(''),
  joinedBefore: z.string().trim().regex(/^$|^\d{4}-\d{2}-\d{2}$/).default(''),
  sortBy: z
    .enum(['name', 'points', 'verification', 'devices', 'joined', 'tasks', 'votes'])
    .default('name'),
  sortDir: z.enum(['asc', 'desc']).default('asc'),
};
const schemas = {
  contexts: z.object({}).strict(),
  units: org.extend({ page, search: z.string().trim().max(120).default('') }).strict(),
  list: org.extend({ page, pageSize, ...filterFields }).strict(),
  export: org.extend(filterFields).strict(),
  detail: org.extend({ memberId: uuid, unitId: uuid.optional(), page }).strict(),
  segments_list: org.strict(),
  segment_save: org
    .extend({
      segmentId: uuid.optional(),
      name: z.string().trim().min(1).max(80),
      definition: z.record(z.string(), z.unknown()).refine(
        (v) => Buffer.byteLength(JSON.stringify(v), 'utf8') <= 8192,
        'Segment definition too large'
      ),
    })
    .strict(),
  segment_delete: org.extend({ segmentId: uuid }).strict(),
};
export async function memberDirectoryCommand(
  session: Pick<AdminSessionIdentity, 'sessionId' | 'sessionTokenHash'>,
  operation: keyof typeof schemas,
  input: unknown
): Promise<any> {
  const parsed = schemas[operation].safeParse(input);
  if (!parsed.success) throw new ReviewError(400, 'INVALID_REQUEST');
  const args = parsed.data,
    params = [
      session.sessionId,
      session.sessionTokenHash,
      operation,
      'organizationId' in args ? args.organizationId : null,
      JSON.stringify(args),
    ];
  try {
    return await retryDeadlockedTransaction(async (client) => {
      await client.query('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
      const read = async () =>
        (await client.query('SELECT ertad.member_directory_command($1,$2,$3,$4,$5) result', params))
          .rows[0].result;
      const first = await read();
      const auditEvent =
        operation === 'segment_save'
          ? 'MEMBER_SEGMENT_SAVED'
          : operation === 'segment_delete'
            ? 'MEMBER_SEGMENT_DELETED'
            : 'MEMBER_DIRECTORY_READ';
      await SecurityService.logAuditEventInTransaction(client, auditEvent, first.audit);
      const data =
        operation === 'segment_save' || operation === 'segment_delete'
          ? first.data
          : (await read()).data;
      if (
        operation === 'detail' &&
        data &&
        typeof data === 'object' &&
        'organizationId' in args &&
        'memberId' in args
      ) {
        const vq = await client.query<{
          v: {
            assuranceLevel?: string;
            citizenshipCountry?: string;
            sodCscaVerified?: boolean;
            livenessScore?: number | null;
            faceMatchScore?: number | null;
            verifiedAt?: string | null;
            portraitCipher?: string | null;
            documentCount?: number;
            activeDeviceCount?: number;
            linkedGoogleCount?: number;
            documents?: Array<{
              id: string;
              documentKind?: 'eid_card' | 'passport' | 'other';
              documentFingerprint?: string;
              issuingCountry?: string;
              sodCscaVerified?: boolean;
              livenessScore?: number | null;
              faceMatchScore?: number | null;
              portraitCipher?: string | null;
              selfieCipher?: string | null;
              documentNumberCipher?: string | null;
              personalNumberCipher?: string | null;
              legalNameCipher?: string | null;
              dateOfBirthCipher?: string | null;
              createdAt?: string;
            }>;
            verificationLog?: Array<{
              id: string;
              sessionKind?: 'enrollment' | 'reauth';
              status?: string;
              sodCscaVerified?: boolean;
              livenessScore?: number | null;
              faceMatchScore?: number | null;
              createdAt?: string;
            }>;
          } | null;
        }>(
          'SELECT ertad.member_directory_verification_summary($1,$2,$3,$4) AS v',
          [
            session.sessionId,
            session.sessionTokenHash,
            args.organizationId,
            args.memberId,
          ]
        );
        const raw = vq.rows[0]?.v ?? null;
        if (raw) {
          let portraitDataUrl: string | null = null;
          if (raw.portraitCipher) {
            try {
              const dec = decryptSensitiveValue(raw.portraitCipher);
              if (dec && dec.length >= 16) {
                portraitDataUrl = `data:image/jpeg;base64,${dec}`;
              }
            } catch {
              portraitDataUrl = null;
            }
          }
          const decryptText = (cipher?: string | null): string | null => {
            if (!cipher) return null;
            try {
              const dec = decryptSensitiveValue(cipher);
              return dec ? dec : null;
            } catch {
              return null;
            }
          };
          const docs = Array.isArray(raw.documents)
            ? raw.documents.map((doc) => {
                const rawDocPortrait = decryptText(doc.portraitCipher);
                const docPortraitDataUrl =
                  rawDocPortrait && rawDocPortrait.length >= 16
                    ? `data:image/jpeg;base64,${rawDocPortrait}`
                    : null;
                const rawSelfie = decryptText(doc.selfieCipher);
                const selfieDataUrl =
                  rawSelfie && rawSelfie.length >= 16
                    ? `data:image/jpeg;base64,${rawSelfie}`
                    : null;
                return {
                  id: doc.id,
                  documentKind: doc.documentKind ?? 'eid_card',
                  documentFingerprint: doc.documentFingerprint ?? '',
                  issuingCountry: doc.issuingCountry ?? '',
                  sodCscaVerified: doc.sodCscaVerified === true,
                  livenessScore:
                    typeof doc.livenessScore === 'number' ? doc.livenessScore : null,
                  faceMatchScore:
                    typeof doc.faceMatchScore === 'number' ? doc.faceMatchScore : null,
                  portraitDataUrl: docPortraitDataUrl,
                  selfieDataUrl,
                  documentNumber: decryptText(doc.documentNumberCipher),
                  personalNumber: decryptText(doc.personalNumberCipher),
                  legalName: decryptText(doc.legalNameCipher),
                  dateOfBirth: decryptText(doc.dateOfBirthCipher),
                  createdAt: doc.createdAt ?? '',
                };
              })
            : [];
          let hasDisclosedPii = Boolean(
            portraitDataUrl ||
              docs.some(
                (d) =>
                  d.portraitDataUrl ||
                  d.selfieDataUrl ||
                  d.legalName ||
                  d.personalNumber ||
                  d.documentNumber ||
                  d.dateOfBirth
              )
          );
          if (hasDisclosedPii) {
            await SecurityService.logAuditEventInTransaction(client, 'MEMBER_PORTRAIT_VIEWED', {
              organizationId: args.organizationId,
              targetMemberId: args.memberId,
              documentCount: docs.length,
            });
          }
          data.verification = {
            assuranceLevel: raw.assuranceLevel ?? 'google_scoped',
            citizenshipCountry: raw.citizenshipCountry ?? '',
            sodCscaVerified: raw.sodCscaVerified === true,
            livenessScore:
              typeof raw.livenessScore === 'number' ? raw.livenessScore : null,
            faceMatchScore:
              typeof raw.faceMatchScore === 'number' ? raw.faceMatchScore : null,
            verifiedAt: raw.verifiedAt ?? null,
            portraitDataUrl,
            documentCount:
              typeof raw.documentCount === 'number' ? raw.documentCount : docs.length,
            activeDeviceCount:
              typeof raw.activeDeviceCount === 'number' ? raw.activeDeviceCount : 0,
            linkedGoogleCount:
              typeof raw.linkedGoogleCount === 'number' ? raw.linkedGoogleCount : 0,
            documents: docs,
            verificationLog: Array.isArray(raw.verificationLog) ? raw.verificationLog : [],
          };
        }
        const p360 = await client.query<{ p: Record<string, unknown> | null }>(
          'SELECT ertad.member_directory_profile_360($1,$2,$3,$4) AS p',
          [
            session.sessionId,
            session.sessionTokenHash,
            args.organizationId,
            args.memberId,
          ]
        );
        if (p360.rows[0]?.p) {
          const profile = { ...p360.rows[0].p };
          let fullPhone: string | null = null;
          if (typeof profile.phoneCipher === 'string' && profile.phoneCipher.length > 0) {
            try {
              fullPhone = decryptSensitiveValue(profile.phoneCipher) || null;
              if (fullPhone) {
                await SecurityService.logAuditEventInTransaction(
                  client,
                  'MEMBER_IDENTITY_DISCLOSED',
                  {
                    organizationId: args.organizationId,
                    targetMemberId: args.memberId,
                    field: 'phoneNumber',
                  }
                );
              }
            } catch {
              fullPhone = null;
            }
          }
          delete profile.phoneCipher;
          profile.phoneNumber = fullPhone ?? (typeof profile.phoneHint === 'string' ? profile.phoneHint : '');
          data.profile360 = profile;
        }
      }
      return data;
    });
  } catch (error) {
    const code = (error as { code?: string }).code;
    if (code === '42501') throw new ReviewError(403, 'ACCESS_DENIED');
    if (['22023', '22P02'].includes(code ?? '')) throw new ReviewError(400, 'INVALID_REQUEST');
    throw error;
  }
}
export function createMemberDirectoryRouter(): Router {
  const router = Router();
  router.use(requireAdmin);
  for (const operation of ['contexts', 'units', 'list', 'export', 'detail'] as const)
    router.get('/' + operation, async (req, res, next) => {
      try {
        res
          .set('Cache-Control', 'no-store')
          .json(await memberDirectoryCommand(req.adminSession!, operation, req.query));
      } catch (error) {
        next(error);
      }
    });
  router.get('/segments', async (req, res, next) => {
    try {
      res
        .set('Cache-Control', 'no-store')
        .json(await memberDirectoryCommand(req.adminSession!, 'segments_list', req.query));
    } catch (error) {
      next(error);
    }
  });
  router.post('/segments', requireAdminCsrf, async (req, res, next) => {
    try {
      res
        .set('Cache-Control', 'no-store')
        .json(await memberDirectoryCommand(req.adminSession!, 'segment_save', req.body));
    } catch (error) {
      next(error);
    }
  });
  router.delete('/segments/:segmentId', requireAdminCsrf, async (req, res, next) => {
    try {
      const organizationId = req.query.organizationId ?? req.body?.organizationId;
      res.set('Cache-Control', 'no-store').json(
        await memberDirectoryCommand(req.adminSession!, 'segment_delete', {
          organizationId,
          segmentId: req.params.segmentId,
        })
      );
    } catch (error) {
      next(error);
    }
  });
  return router;
}
