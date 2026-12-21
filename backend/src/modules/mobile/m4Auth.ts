import { createHash, randomBytes } from 'node:crypto';
import { Router, type NextFunction, type Request, type Response } from 'express';
import { z } from 'zod';
import { retryDeadlockedTransaction } from '../../db/client';
import { DeviceAttestationService } from '../../services/deviceAttestation';
import {
  computeLookupHmac,
  decryptSensitiveValue,
  encryptSensitiveValue,
} from '../../services/secretEncryption';
import { SecurityService } from '../../services/security';
import { ReviewError } from '../governance/reviews';
import {
  evaluateInHouseFaceMatch,
  findDuplicatePeerFace,
  isDevAttestationAllowed,
  isSyntheticBiometricAllowed,
} from './biometricEvaluator';
import {
  readGoogleOidcPublicConfig,
  verifyGoogleOidcToken,
  type GoogleTokenVerifierFn,
} from './googleOidc';

export { readGoogleOidcPublicConfig, verifyGoogleOidcToken, type GoogleTokenVerifierFn };

const challengeSchema = z
  .object({
    platform: z.enum(['android', 'ios']),
  })
  .strict();

const verifyAttestationSchema = z
  .object({
    platform: z.enum(['android', 'ios']),
    provider: z.enum(['play_integrity_standard', 'play_integrity', 'app_attest', 'device_check']),
    deviceId: z.string().min(8).max(128),
    appId: z.string().min(3).max(160),
    nonce: z.string().min(32).max(128),
    token: z.string().min(8).max(16384),
    counter: z.number().int().min(0).default(0),
    credentialSubject: z.string().max(128).optional(),
  })
  .strict();

const bindGoogleSchema = z
  .object({
    idToken: z.string().min(16).max(8192),
    emailHint: z.string().trim().email().max(160).optional(),
    makePrimary: z.boolean().optional(),
  })
  .strict();

const googleAccountActionSchema = z
  .object({
    accountId: z.string().uuid(),
  })
  .strict();

const completeBiometricSchema = z
  .object({
    deviceId: z.string().min(8).max(128).optional(),
    sodCscaVerified: z.boolean(),
    citizenshipCountry: z.string().trim().min(2).max(3),
    livenessScore: z.number().min(0).max(1).optional(),
    faceMatchScore: z.number().min(0).max(1).optional(),
    personSubjectKey: z.string().min(6).max(256),
    documentKind: z.enum(['eid_card', 'passport', 'other']).optional(),
    biometricTemplate: z.string().min(16).max(8192).optional(),
    docPortraitBase64: z.string().max(1_500_000).optional(),
    selfieBase64: z.string().max(1_500_000).optional(),
    documentNumber: z.string().trim().max(64).optional(),
    personalNumber: z.string().trim().max(64).optional(),
    legalName: z.string().trim().max(160).optional(),
    dateOfBirth: z.string().trim().max(32).optional(),
  })
  .strict();

const statusQuerySchema = z
  .object({
    deviceId: z.string().min(8).max(128).optional(),
  })
  .strict();

const reauthBiometricSchema = z
  .object({
    livenessScore: z.number().min(0).max(1).optional(),
    faceMatchScore: z.number().min(0).max(1).optional(),
    deviceId: z.string().min(8).max(128).optional(),
    platform: z.enum(['android', 'ios']).optional(),
    appId: z.string().min(3).max(160).optional(),
    selfieBase64: z.string().max(1_500_000).optional(),
    attestationToken: z.string().min(8).max(16384).optional(),
    attestationNonce: z.string().min(32).max(128).optional(),
    attestationProvider: z
      .enum(['play_integrity_standard', 'play_integrity', 'app_attest', 'device_check'])
      .optional(),
  })
  .strict();

const referralSummaryQuerySchema = z
  .object({
    organizationId: z.string().uuid(),
  })
  .strict();

const referralRedeemSchema = z
  .object({
    organizationId: z.string().uuid(),
    unitId: z.string().uuid().optional(),
    code: z.string().trim().min(6).max(32),
  })
  .strict();

const notificationChannelUpdateSchema = z
  .object({
    channel: z.enum(['push', 'telegram', 'whatsapp', 'viber']),
    enabled: z.boolean(),
    handle: z.string().trim().max(512).optional(),
  })
  .strict();

const memberPhoneUpdateSchema = z
  .object({
    phone: z.string().trim().regex(/^\+?[0-9\s\-()]{7,24}$/).optional(),
    clear: z.boolean().optional(),
  })
  .strict()
  .refine((v) => v.clear === true || Boolean(v.phone), {
    message: 'phone or clear required',
  });

const memberRegionUpdateSchema = z
  .object({
    regionCode: z.string().trim().regex(/^[A-Za-z0-9_-]{2,32}$/).optional(),
    clear: z.boolean().optional(),
  })
  .strict()
  .refine((v) => v.clear === true || Boolean(v.regionCode), {
    message: 'regionCode or clear required',
  });

function maskPhone(raw: string): string {
  const digits = raw.replace(/[^0-9+]/g, '');
  if (digits.length <= 5) return '****';
  return `${digits.slice(0, 5)}***${digits.slice(-2)}`;
}

function maskChannelHandle(raw?: string): string {
  const clean = (raw ?? '').trim();
  if (!clean) return '';
  if (clean.length <= 4) return '****';
  return `${clean.slice(0, 3)}***${clean.slice(-2)}`;
}

export function mapM4Error(error: unknown, next: NextFunction): void {
  if (error instanceof z.ZodError) {
    next(new ReviewError(400, 'INVALID_REQUEST'));
    return;
  }
  const code = (error as { code?: string })?.code;
  if (code === '42501') {
    next(new ReviewError(403, 'ACCESS_DENIED'));
    return;
  }
  if (code === '23505') {
    next(new ReviewError(409, 'DUPLICATE_PERSON_PROOF'));
    return;
  }
  if (code === '22023' || code === '22P02' || code === '23514') {
    next(new ReviewError(400, 'INVALID_REQUEST'));
    return;
  }
  next(error);
}

/**
 * M4 Mobile Assurance Router:
 * - Hybrid Google OIDC + server-owned session assurance
 * - Replay-protected Device Attestation (`Play Integrity` / `App Attest`)
 * - eID Biometric & SOD/CSCA verification with keyed person-uniqueness & TTL purge
 */
export function createMobileM4Router(): Router {
  const router = Router();

  router.get('/status', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const query = statusQuerySchema.parse(req.query);
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'status',
            JSON.stringify(query.deviceId ? { deviceId: query.deviceId } : {}),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/attestation/challenge', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = challengeSchema.parse(req.body);
      const nonce = randomBytes(32).toString('hex');
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'issue_challenge',
            JSON.stringify({ nonce, platform: parsed.platform }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/attestation/verify', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = verifyAttestationSchema.parse(req.body);

      const allowDevSim =
        isDevAttestationAllowed() &&
        parsed.token.startsWith('dev-attest-') &&
        parsed.token.length >= 16;

      let mappedVerdict: 'strong' | 'basic' | 'unverified' = 'unverified';
      let keyIdHash = createHash('sha256').update(parsed.deviceId).digest('hex');

      if (allowDevSim) {
        mappedVerdict = 'strong';
        keyIdHash = createHash('sha256').update(parsed.token).digest('hex');
      } else {
        const att = await DeviceAttestationService.verify(
          parsed.platform,
          parsed.provider,
          parsed.token,
          parsed.nonce,
          parsed.credentialSubject
        );
        if (!att.success) {
          throw new ReviewError(403, 'ATTESTATION_FAILED');
        }
        mappedVerdict =
          att.verdict === 'MEETS_STRONG' || att.verdict === 'HARDWARE_BACKED'
            ? 'strong'
            : att.verdict === 'MEETS_BASIC'
              ? 'basic'
              : 'unverified';
        if (att.deviceKeyHash) {
          keyIdHash = createHash('sha256').update(att.deviceKeyHash).digest('hex');
        }
      }

      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'verify_attestation',
            JSON.stringify({
              nonce: parsed.nonce,
              deviceId: parsed.deviceId,
              platform: parsed.platform,
              appId: parsed.appId,
              keyIdHash,
              verdict: mappedVerdict,
              counter: parsed.counter,
            }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.get('/google/config', async (_req: Request, res: Response, next: NextFunction) => {
    try {
      res.set('Cache-Control', 'no-store').json(await readGoogleOidcPublicConfig());
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/google/bind', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = bindGoogleSchema.parse(req.body);
      const { googleSubHash, emailHint } = await verifyGoogleOidcToken(parsed.idToken, parsed.emailHint);

      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'bind_google',
            JSON.stringify({
              googleSubHash,
              emailHint,
              makePrimary: parsed.makePrimary === true,
            }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/google/remove', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = googleAccountActionSchema.parse(req.body);
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'remove_google',
            JSON.stringify({ accountId: parsed.accountId }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/google/primary', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = googleAccountActionSchema.parse(req.body);
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'set_primary_google',
            JSON.stringify({ accountId: parsed.accountId }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/biometric/complete', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = completeBiometricSchema.parse(req.body);
      const allowSynthetic = isSyntheticBiometricAllowed();

      const personUniquenessHash = computeLookupHmac(
        'person-uniqueness',
        `ertad-person-uniqueness-v1\0${parsed.personSubjectKey}`
      );
      let biometricTemplateCipher = parsed.biometricTemplate
        ? encryptSensitiveValue(parsed.biometricTemplate)
        : null;
      let biometricTemplateDigest = parsed.biometricTemplate
        ? computeLookupHmac('biometric-template', `ertad-biometric-template-v1\0${parsed.biometricTemplate}`)
        : null;
      const rawPortrait = (parsed.docPortraitBase64 ?? '')
        .trim()
        .replace(/^data:image\/[a-zA-Z0-9.+-]+;base64,/, '');
      const portraitCipher =
        rawPortrait.length >= 32 ? encryptSensitiveValue(rawPortrait) : null;
      const documentKind = parsed.documentKind ?? 'eid_card';
      const documentSeed =
        rawPortrait.length >= 32
          ? createHash('sha256').update(rawPortrait).digest('hex')
          : parsed.personSubjectKey;
      const documentFingerprint = computeLookupHmac(
        'document-fingerprint',
        `ertad-doc-v1\0${documentKind}\0${documentSeed}`
      );

      let effectiveLivenessScore = parsed.livenessScore ?? 0;
      let effectiveFaceMatchScore = parsed.faceMatchScore ?? 0;
      let faceEmbeddingCipher: string | null = null;

      if (!allowSynthetic) {
        if (!parsed.selfieBase64 || parsed.selfieBase64.trim().length < 128 || rawPortrait.length < 128) {
          throw new ReviewError(400, 'BIOMETRIC_MEDIA_REQUIRED');
        }
      }

      if (parsed.selfieBase64 && rawPortrait.length >= 128) {
        const matchEval = await evaluateInHouseFaceMatch(parsed.selfieBase64, rawPortrait);
        if (matchEval.evaluated) {
          effectiveFaceMatchScore = matchEval.error
            ? 0
            : typeof matchEval.score === 'number'
              ? matchEval.score
              : 0;
          effectiveLivenessScore = matchEval.error
            ? 0
            : typeof matchEval.livenessScore === 'number'
              ? Math.max(
                  0,
                  Math.min(
                    0.999,
                    process.env.NODE_ENV === 'production' || parsed.livenessScore == null
                      ? matchEval.livenessScore
                      : Math.min(parsed.livenessScore, matchEval.livenessScore)
                  )
                )
              : process.env.NODE_ENV === 'production'
                ? 0
                : effectiveLivenessScore;

          if (!matchEval.error && Array.isArray(matchEval.embedding2) && matchEval.embedding2.length >= 128) {
            const peers = await retryDeadlockedTransaction(async (client) => {
              const q = await client.query<{
                result: Array<{ memberId: string; faceEmbeddingCipher: string }>;
              }>('SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result', [
                session.sessionId,
                session.sessionTokenHash,
                'list_peer_embeddings',
                '{}',
              ]);
              return q.rows[0]?.result ?? [];
            });
            const matchedMemberId = await findDuplicatePeerFace(matchEval.embedding2, peers);
            if (matchedMemberId) {
              await retryDeadlockedTransaction(async (client) => {
                await client.query('SELECT ertad.mobile_m4_command($1, $2, $3, $4)', [
                  session.sessionId,
                  session.sessionTokenHash,
                  'record_failed_attempt',
                  JSON.stringify({
                    sessionKind: 'enrollment',
                    livenessScore: effectiveLivenessScore,
                    faceMatchScore: effectiveFaceMatchScore,
                  }),
                ]);
                await SecurityService.logAuditEventInTransaction(
                  client,
                  'BIOMETRIC_DUPLICATE_FACE_BLOCKED',
                  { matchedMemberId }
                );
              }).catch(() => {});
              throw new ReviewError(409, 'DUPLICATE_BIOMETRIC_FACE');
            }
            const serializedEmbedding = JSON.stringify(matchEval.embedding2);
            faceEmbeddingCipher = encryptSensitiveValue(serializedEmbedding);
            biometricTemplateCipher = encryptSensitiveValue(serializedEmbedding);
            biometricTemplateDigest = computeLookupHmac(
              'biometric-template',
              `ertad-biometric-template-v1\0${serializedEmbedding}`
            );
          }
        } else if (
          !allowSynthetic ||
          process.env.NODE_ENV === 'production' ||
          process.env.ERTAD_REQUIRE_INHOUSE_BIOMETRIC === 'true'
        ) {
          throw new ReviewError(503, 'BIOMETRIC_SERVICE_UNAVAILABLE');
        }
      }

      const rawSelfie = (parsed.selfieBase64 ?? '')
        .trim()
        .replace(/^data:image\/[a-zA-Z0-9.+-]+;base64,/, '');
      const selfieCipher =
        rawSelfie.length >= 32 ? encryptSensitiveValue(rawSelfie) : null;
      const documentNumberCipher = parsed.documentNumber
        ? encryptSensitiveValue(parsed.documentNumber)
        : null;
      const personalNumberCipher = parsed.personalNumber
        ? encryptSensitiveValue(parsed.personalNumber)
        : null;
      const legalNameCipher = parsed.legalName
        ? encryptSensitiveValue(parsed.legalName)
        : null;
      const dateOfBirthCipher = parsed.dateOfBirth
        ? encryptSensitiveValue(parsed.dateOfBirth)
        : null;

      const result = await (async () => {
        try {
          return await retryDeadlockedTransaction(async (client) => {
            const q = await client.query<{ result: unknown }>(
              'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
              [
                session.sessionId,
                session.sessionTokenHash,
                'complete_biometric',
                JSON.stringify({
                  deviceId: parsed.deviceId ?? null,
                  sodCscaVerified: parsed.sodCscaVerified,
                  citizenshipCountry: parsed.citizenshipCountry,
                  livenessScore: effectiveLivenessScore,
                  faceMatchScore: effectiveFaceMatchScore,
                  personUniquenessHash,
                  documentKind,
                  documentFingerprint,
                  biometricTemplateCipher,
                  biometricTemplateDigest,
                  portraitCipher,
                  faceEmbeddingCipher,
                }),
              ]
            );
            if (
              documentNumberCipher ||
              personalNumberCipher ||
              legalNameCipher ||
              dateOfBirthCipher ||
              selfieCipher
            ) {
              await client.query(
                'SELECT ertad.mobile_m4_store_doc_claims($1, $2, $3)',
                [
                  session.sessionId,
                  session.sessionTokenHash,
                  JSON.stringify({
                    documentNumberCipher,
                    personalNumberCipher,
                    legalNameCipher,
                    dateOfBirthCipher,
                    selfieCipher,
                  }),
                ]
              );
            }
            return q.rows[0]?.result;
          });
        } catch (dbErr) {
          const msg = (dbErr as { message?: string })?.message ?? '';
          if ((dbErr as { code?: string })?.code === '42501' && msg.toLowerCase().includes('threshold')) {
            await retryDeadlockedTransaction(async (client) => {
              await client.query('SELECT ertad.mobile_m4_command($1, $2, $3, $4)', [
                session.sessionId,
                session.sessionTokenHash,
                'record_failed_attempt',
                JSON.stringify({
                  sessionKind: 'enrollment',
                  livenessScore: effectiveLivenessScore,
                  faceMatchScore: effectiveFaceMatchScore,
                }),
              ]);
            }).catch(() => {});
          }
          throw dbErr;
        }
      })();
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/biometric/reauth', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = reauthBiometricSchema.parse(req.body);
      const allowSynthetic = isSyntheticBiometricAllowed();

      if (!allowSynthetic && (!parsed.selfieBase64 || parsed.selfieBase64.trim().length < 128)) {
        throw new ReviewError(400, 'BIOMETRIC_MEDIA_REQUIRED');
      }

      let verifiedDeviceBinding:
        | {
            deviceId: string;
            platform: 'android' | 'ios';
            appId: string;
            keyIdHash: string;
            verdict: 'strong' | 'basic';
            counter: number;
          }
        | undefined;

      if (parsed.deviceId) {
        if (parsed.attestationToken && parsed.attestationNonce) {
          const allowDevToken =
            isDevAttestationAllowed() &&
            parsed.attestationToken.startsWith('dev-attest-') &&
            parsed.attestationToken.length >= 16;
          if (allowDevToken) {
            verifiedDeviceBinding = {
              deviceId: parsed.deviceId,
              platform: parsed.platform ?? 'android',
              appId: parsed.appId ?? 'ge.ertad.mobile',
              keyIdHash: createHash('sha256').update(parsed.attestationToken).digest('hex'),
              verdict: 'strong',
              counter: Math.floor(Date.now() / 1000),
            };
          } else {
            const att = await DeviceAttestationService.verify(
              parsed.platform ?? 'android',
              parsed.attestationProvider ??
                (parsed.platform === 'ios' ? 'app_attest' : 'play_integrity_standard'),
              parsed.attestationToken,
              parsed.attestationNonce,
              req.adminUser?.id
            );
            const verdict =
              att.verdict === 'MEETS_STRONG' || att.verdict === 'HARDWARE_BACKED'
                ? 'strong'
                : att.verdict === 'MEETS_BASIC'
                  ? 'basic'
                  : 'unverified';
            if (!att.success || verdict === 'unverified') {
              throw new ReviewError(403, 'ATTESTATION_FAILED');
            }
            verifiedDeviceBinding = {
              deviceId: parsed.deviceId,
              platform: parsed.platform ?? 'android',
              appId: parsed.appId ?? 'ge.ertad.mobile',
              keyIdHash: createHash('sha256')
                .update(att.deviceKeyHash ?? parsed.deviceId)
                .digest('hex'),
              verdict,
              counter: Math.floor(Date.now() / 1000),
            };
          }
        } else if (allowSynthetic && isDevAttestationAllowed()) {
          verifiedDeviceBinding = {
            deviceId: parsed.deviceId,
            platform: parsed.platform ?? 'android',
            appId: parsed.appId ?? 'ge.ertad.mobile',
            keyIdHash: createHash('sha256').update(parsed.deviceId).digest('hex'),
            verdict: 'strong',
            counter: Math.floor(Date.now() / 1000),
          };
        } else {
          // Require pre-existing active attested device binding; never forge `verdict: 'strong'`.
          const deviceStatus = await retryDeadlockedTransaction(async (client) => {
            const q = await client.query<{
              result: { deviceTrusted?: boolean };
            }>('SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result', [
              session.sessionId,
              session.sessionTokenHash,
              'status',
              JSON.stringify({ deviceId: parsed.deviceId }),
            ]);
            return q.rows[0]?.result;
          });
          if (!deviceStatus?.deviceTrusted) {
            throw new ReviewError(403, 'ATTESTATION_REQUIRED');
          }
        }
      }

      let effectiveLivenessScore = parsed.livenessScore ?? 0;
      let effectiveFaceMatchScore = parsed.faceMatchScore ?? 0;
      let faceMatchEvaluated = false;

      if (parsed.selfieBase64) {
        const ref = await retryDeadlockedTransaction(async (client) => {
          const q = await client.query<{
            result: { portraitCipher?: string | null; hasPortrait?: boolean };
          }>('SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result', [
            session.sessionId,
            session.sessionTokenHash,
            'get_reauth_reference',
            '{}',
          ]);
          return q.rows[0]?.result;
        });

        if (typeof ref?.portraitCipher === 'string' && ref.portraitCipher.length > 0) {
          const storedPortrait = decryptSensitiveValue(ref.portraitCipher);
          const matchEval = await evaluateInHouseFaceMatch(parsed.selfieBase64, storedPortrait);
          if (matchEval.evaluated) {
            faceMatchEvaluated = true;
            effectiveFaceMatchScore = matchEval.error
              ? 0
              : typeof matchEval.score === 'number'
                ? matchEval.score
                : 0;
            effectiveLivenessScore = matchEval.error
              ? 0
              : typeof matchEval.livenessScore === 'number'
                ? Math.max(
                    0,
                    Math.min(
                      0.999,
                      process.env.NODE_ENV === 'production' || parsed.livenessScore == null
                        ? matchEval.livenessScore
                        : Math.min(parsed.livenessScore, matchEval.livenessScore)
                    )
                  )
                : process.env.NODE_ENV === 'production'
                  ? 0
                  : effectiveLivenessScore;
          } else if (
            !allowSynthetic ||
            process.env.NODE_ENV === 'production' ||
            process.env.ERTAD_REQUIRE_INHOUSE_BIOMETRIC === 'true'
          ) {
            throw new ReviewError(503, 'BIOMETRIC_SERVICE_UNAVAILABLE');
          }
        } else if (!allowSynthetic) {
          throw new ReviewError(400, 'BIOMETRIC_REFERENCE_UNAVAILABLE');
        }
      }

      const result = await (async () => {
        try {
          return await retryDeadlockedTransaction(async (client) => {
            const q = await client.query<{ result: Record<string, unknown> }>(
              'SELECT ertad.mobile_m4_command($1, $2, $3, $4) AS result',
              [
                session.sessionId,
                session.sessionTokenHash,
                'verify_reauth',
                JSON.stringify({
                  livenessScore: effectiveLivenessScore,
                  faceMatchScore: effectiveFaceMatchScore,
                  ...(verifiedDeviceBinding ?? {}),
                }),
              ]
            );
            return q.rows[0]?.result ?? {};
          });
        } catch (dbErr) {
          const msg = (dbErr as { message?: string })?.message ?? '';
          if ((dbErr as { code?: string })?.code === '42501' && msg.toLowerCase().includes('threshold')) {
            await retryDeadlockedTransaction(async (client) => {
              await client.query('SELECT ertad.mobile_m4_command($1, $2, $3, $4)', [
                session.sessionId,
                session.sessionTokenHash,
                'record_failed_attempt',
                JSON.stringify({
                  sessionKind: 'reauth',
                  deviceId: parsed.deviceId ?? null,
                  livenessScore: effectiveLivenessScore,
                  faceMatchScore: effectiveFaceMatchScore,
                }),
              ]);
            }).catch(() => {});
          }
          throw dbErr;
        }
      })();
      res.set('Cache-Control', 'no-store').json({
        ...result,
        faceMatchEvaluated,
        faceMatchScore: effectiveFaceMatchScore,
      });
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.get('/referrals/summary', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = referralSummaryQuerySchema.parse(req.query);
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_referral_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'summary',
            JSON.stringify({ organizationId: parsed.organizationId }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/referrals/redeem', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = referralRedeemSchema.parse(req.body);
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_referral_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'redeem',
            JSON.stringify({
              organizationId: parsed.organizationId,
              unitId: parsed.unitId ?? null,
              code: parsed.code,
            }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.get('/channels', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_notification_channels_command($1, $2, $3, $4) AS result',
          [session.sessionId, session.sessionTokenHash, 'get', JSON.stringify({})]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/channels', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = notificationChannelUpdateSchema.parse(req.body);
      const handleCipher = parsed.handle ? encryptSensitiveValue(parsed.handle) : null;
      const handleHint = maskChannelHandle(parsed.handle);
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_notification_channels_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'set',
            JSON.stringify({
              channel: parsed.channel,
              enabled: parsed.enabled,
              handleCipher,
              handleHint,
            }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.get('/profile', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_profile_command($1, $2, $3, $4) AS result',
          [session.sessionId, session.sessionTokenHash, 'get', JSON.stringify({})]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/profile/phone', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = memberPhoneUpdateSchema.parse(req.body);
      const isClear = parsed.clear === true;
      const phoneCipher = !isClear && parsed.phone ? encryptSensitiveValue(parsed.phone) : null;
      const phoneHint = !isClear && parsed.phone ? maskPhone(parsed.phone) : '';
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_profile_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'set_phone',
            JSON.stringify({
              clear: isClear,
              phoneCipher,
              phoneHint,
            }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  router.post('/profile/region', async (req: Request, res: Response, next: NextFunction) => {
    try {
      const session = req.adminSession!;
      const parsed = memberRegionUpdateSchema.parse(req.body);
      const isClear = parsed.clear === true;
      const result = await retryDeadlockedTransaction(async (client) => {
        const q = await client.query<{ result: unknown }>(
          'SELECT ertad.mobile_profile_command($1, $2, $3, $4) AS result',
          [
            session.sessionId,
            session.sessionTokenHash,
            'set_region',
            JSON.stringify({
              clear: isClear,
              regionCode: isClear ? '' : (parsed.regionCode ?? ''),
            }),
          ]
        );
        return q.rows[0]?.result;
      });
      res.set('Cache-Control', 'no-store').json(result);
    } catch (error) {
      mapM4Error(error, next);
    }
  });

  return router;
}
