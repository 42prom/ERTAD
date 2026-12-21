import { OAuth2Client, type TokenPayload } from 'google-auth-library';
import { retryDeadlockedTransaction } from '../../db/client';
import { computeLegacyLookupHmac, computeLookupHmac } from '../../services/secretEncryption';
import { ReviewError } from '../governance/reviews';

const googleOidcClient = new OAuth2Client();
const ALLOWED_GOOGLE_ISSUERS = new Set(['accounts.google.com', 'https://accounts.google.com']);

export function maskEmail(raw: string): string {
  const clean = raw.trim().toLowerCase();
  const at = clean.indexOf('@');
  if (at <= 0) return '';
  const local = clean.slice(0, at);
  const domain = clean.slice(at);
  const prefix = local.slice(0, Math.min(2, local.length));
  return `${prefix}***${domain}`.slice(0, 120);
}

export async function readGoogleOidcPublicConfig(): Promise<{
  enabled: boolean;
  webClientId: string;
  androidClientId: string;
  iosClientId: string;
}> {
  const q = await retryDeadlockedTransaction(async (client) => {
    const r = await client.query<{
      cfg: { enabled?: boolean; publicConfig?: Record<string, string> };
    }>('SELECT ertad.get_google_oidc_runtime_config() AS cfg');
    return r.rows[0]?.cfg;
  });
  const envClientId = process.env.GOOGLE_OIDC_CLIENT_ID?.trim() ?? '';
  const envWebClientId = process.env.GOOGLE_OIDC_WEB_CLIENT_ID?.trim() ?? '';
  const androidClientId = q?.publicConfig?.androidClientId?.trim() || envClientId;
  const webClientId =
    q?.publicConfig?.webClientId?.trim() || envWebClientId || envClientId || androidClientId;
  const iosClientId = q?.publicConfig?.iosClientId?.trim() || envClientId;
  return {
    enabled: Boolean(q?.enabled || envClientId || envWebClientId),
    webClientId,
    androidClientId,
    iosClientId,
  };
}

export type GoogleTokenVerifierFn = (opts: {
  idToken: string;
  audience: string[];
}) => Promise<TokenPayload | undefined>;

export async function verifyGoogleOidcToken(
  idToken: string,
  emailHintInput?: string,
  verifier?: GoogleTokenVerifierFn
): Promise<{ googleSubHash: string; legacyGoogleSubHash?: string; emailHint: string }> {
  // In production, require a locally RS256-verified Google OIDC ID token (JWKS).
  // In non-production dev mode, allow synthetic `dev-google-sub:<id>` for local simulation.
  let subject = '';
  let emailHint = '';
  if (process.env.NODE_ENV !== 'production' && idToken.startsWith('dev-google-sub:')) {
    subject = idToken;
    emailHint = emailHintInput ? maskEmail(emailHintInput) : '';
  } else {
    const envClientIds = [
      process.env.GOOGLE_OIDC_CLIENT_ID?.trim() ?? '',
      process.env.GOOGLE_OIDC_WEB_CLIENT_ID?.trim() ?? '',
    ].filter(Boolean);

    let runtimeCfg: { enabled?: boolean; publicConfig?: Record<string, string> } | undefined;
    try {
      runtimeCfg = await retryDeadlockedTransaction(async (client) => {
        const r = await client.query<{
          cfg: { enabled?: boolean; publicConfig?: Record<string, string> };
        }>('SELECT ertad.get_google_oidc_runtime_config() AS cfg');
        return r.rows[0]?.cfg;
      });
    } catch (err) {
      if (envClientIds.length === 0) throw err;
    }

    const allowedClientIds = Array.from(
      new Set(
        [
          ...envClientIds,
          runtimeCfg?.publicConfig?.webClientId?.trim() ?? '',
          runtimeCfg?.publicConfig?.androidClientId?.trim() ?? '',
          runtimeCfg?.publicConfig?.iosClientId?.trim() ?? '',
        ].filter(Boolean)
      )
    );
    if (allowedClientIds.length === 0) {
      throw new ReviewError(503, 'GOOGLE_OIDC_NOT_CONFIGURED');
    }
    let payload: TokenPayload | undefined;
    try {
      payload = verifier
        ? await verifier({ idToken, audience: allowedClientIds })
        : (
            await googleOidcClient.verifyIdToken({
              idToken,
              audience: allowedClientIds,
            })
          ).getPayload();
    } catch {
      throw new ReviewError(401, 'INVALID_GOOGLE_TOKEN');
    }
    if (
      !payload?.sub ||
      payload.email_verified !== true ||
      !payload.iss ||
      !ALLOWED_GOOGLE_ISSUERS.has(payload.iss)
    ) {
      throw new ReviewError(401, 'INVALID_GOOGLE_TOKEN');
    }
    subject = payload.sub;
    emailHint = payload.email ? maskEmail(payload.email) : '';
  }

  const scopedInput = `ertad-google-sub-v1\0${subject}`;
  const googleSubHash = computeLookupHmac('google-sub', scopedInput);
  const legacyGoogleSubHash = computeLegacyLookupHmac(scopedInput);

  return {
    googleSubHash,
    legacyGoogleSubHash: legacyGoogleSubHash === googleSubHash ? undefined : legacyGoogleSubHash,
    emailHint,
  };
}
