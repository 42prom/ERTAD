import dotenv from 'dotenv';
import { getSecret } from './vault';

dotenv.config({ quiet: true });

const isTest = process.env.NODE_ENV === 'test';
const isDev = process.env.NODE_ENV === 'development';

/** Reads from Vault cache first, falls back to process.env */
const env = (key: string): string | undefined => getSecret(key) ?? process.env[key];

export const getJwtSecret = (): string => {
  const secret = env('JWT_SECRET');
  if (!secret) {
    if (isTest) return 'test-jwt-secret-do-not-use-in-prod';
    throw new Error('FATAL: JWT_SECRET is not defined in environment variables.');
  }
  if (secret.length < 32 && !isTest && !isDev) {
    throw new Error('FATAL: JWT_SECRET is too short (min 32 chars required).');
  }
  return secret;
};

export const getPnHashSecret = (): string => {
  const secret = env('PN_HASH_SECRET');
  if (!secret) {
    if (isTest) return 'test-pn-hash-secret';
    throw new Error('FATAL: PN_HASH_SECRET is not defined in environment variables.');
  }
  return secret;
};

export const getApiKeyEncryptionSecret = (): string => {
  const secret = env('API_KEY_ENCRYPTION_SECRET');
  if (!secret) {
    if (isTest) return 'test-encryption-key-32-chars-long!';
    throw new Error('FATAL: API_KEY_ENCRYPTION_SECRET is not defined.');
  }
  if (secret.length < 32 && !isTest) {
    throw new Error('FATAL: API_KEY_ENCRYPTION_SECRET must be at least 32 characters.');
  }
  return secret;
};

/**
 * Separate lookup-HMAC root secret. If HMAC_LOOKUP_SECRET is omitted in
 * local dev/test environments where API_KEY_ENCRYPTION_SECRET is present,
 * secretEncryption derives a distinct HKDF subkey with domain separation so
 * master key material is never reused raw across AES-GCM and HMAC domains.
 */
export const getHmacLookupSecret = (): string => {
  const explicit = env('HMAC_LOOKUP_SECRET');
  if (explicit) {
    if (explicit.length < 32 && !isTest) {
      throw new Error('FATAL: HMAC_LOOKUP_SECRET must be at least 32 characters.');
    }
    return explicit;
  }
  if (isTest) return 'test-hmac-lookup-secret-32-chars!!';
  return getApiKeyEncryptionSecret();
};

export const getVpnDetectionKeys = () => ({
  ipQualityScore: env('IPQUALITYSCORE_API_KEY'),
  ipHub: env('IPHUB_API_KEY'),
  proxyCheck: env('PROXYCHECK_API_KEY'),
});

export const getAdminPassword = (): string | undefined => env('ADMIN_PASSWORD');

export const getFirebaseConfig = () => ({
  disabled: env('FIREBASE_DISABLED') === 'true',
  serviceAccountJson: env('FIREBASE_SERVICE_ACCOUNT_JSON'),
  serviceAccountPath: env('FIREBASE_SERVICE_ACCOUNT_PATH'),
});

export const getDatabaseUrl = (): string => {
  const url = env('DATABASE_URL');
  if (!url) {
    throw new Error('FATAL: DATABASE_URL is missing.');
  }
  return url;
};

export const getRedisUrl = (): string => {
  const url = env('REDIS_URL');
  if (!url) {
    throw new Error('FATAL: REDIS_URL is missing.');
  }
  return url;
};
