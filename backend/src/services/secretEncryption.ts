import crypto from 'crypto';
import { getApiKeyEncryptionSecret, getHmacLookupSecret } from '../config/secrets';

// Vault is initialized after module loading and before traffic is accepted.
// Resolve lazily so an import cannot pin an environment fallback prematurely.
// Secret values use authenticated AES-256-GCM with an HKDF-SHA256 key (`v3:`).
// Legacy `v2:` (raw SHA-256 GCM) and unprefixed AES-256-CBC remain readable.
const V3_ENCRYPTION_INFO = 'ertad.secret-encryption.v3.aes-256-gcm';
const HMAC_DOMAIN_PREFIX = 'ertad.hmac-lookup.v1.';

const deriveHkdf256 = (secret: string, info: string): Buffer =>
  Buffer.from(
    crypto.hkdfSync(
      'sha256',
      Buffer.from(secret, 'utf8'),
      Buffer.alloc(0),
      Buffer.from(info, 'utf8'),
      32
    )
  );

const encryptionKeyV3 = (): Buffer => deriveHkdf256(getApiKeyEncryptionSecret(), V3_ENCRYPTION_INFO);

const legacyEncryptionKey = (): Buffer =>
  crypto.createHash('sha256').update(getApiKeyEncryptionSecret()).digest();

export function deriveDomainHmacKey(domain: string): Buffer {
  const normalizedDomain = domain.trim();
  if (!normalizedDomain) {
    throw new Error('HMAC domain must be a non-empty string');
  }
  return deriveHkdf256(getHmacLookupSecret(), `${HMAC_DOMAIN_PREFIX}${normalizedDomain}`);
}

export function computeLookupHmac(domain: string, value: string): string {
  return crypto.createHmac('sha256', deriveDomainHmacKey(domain)).update(value, 'utf8').digest('hex');
}

/**
 * Legacy pre-HKDF HMAC formula kept strictly for transparent re-keying of
 * existing `google_sub_hash` lookup rows on sign-in.
 */
export function computeLegacyLookupHmac(value: string): string {
  return crypto.createHmac('sha256', getApiKeyEncryptionSecret()).update(value, 'utf8').digest('hex');
}

export function encryptSensitiveValue(plaintext: string): string {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', encryptionKeyV3(), iv);
  const ciphertext = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `v3:${iv.toString('hex')}:${tag.toString('hex')}:${ciphertext.toString('hex')}`;
}

export function decryptSensitiveValue(value: string): string {
  const parts = value.split(':');
  if ((parts[0] === 'v3' || parts[0] === 'v2') && parts.length === 4) {
    const iv = Buffer.from(parts[1], 'hex');
    const tag = Buffer.from(parts[2], 'hex');
    const ciphertext = Buffer.from(parts[3], 'hex');
    if (iv.length !== 12 || tag.length !== 16) throw new Error('Invalid encrypted value');
    const key = parts[0] === 'v3' ? encryptionKeyV3() : legacyEncryptionKey();
    const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(ciphertext), decipher.final()]).toString('utf8');
  }

  // Backward compatibility for existing AES-CBC settings. Every new write is
  // authenticated HKDF AES-GCM (`v3:`) and naturally upgrades on change.
  if (parts.length === 2) {
    const iv = Buffer.from(parts[0], 'hex');
    if (iv.length !== 16) throw new Error('Invalid legacy encrypted value');
    const decipher = crypto.createDecipheriv('aes-256-cbc', legacyEncryptionKey(), iv);
    return decipher.update(parts[1], 'hex', 'utf8') + decipher.final('utf8');
  }
  throw new Error('Invalid encrypted value format');
}
