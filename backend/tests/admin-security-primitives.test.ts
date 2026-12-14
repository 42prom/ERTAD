import crypto from 'crypto';
import { generateMfaSecret, mfaProvisioningUri, verifyMfaCode } from '../src/services/adminMfa';
import { hashAdminPassword, validateAdminPassword } from '../src/services/adminPassword';
import {
  computeLookupHmac,
  decryptSensitiveValue,
  deriveDomainHmacKey,
  encryptSensitiveValue,
} from '../src/services/secretEncryption';
import { getApiKeyEncryptionSecret } from '../src/config/secrets';

describe('admin MFA', () => {
  it('verifies the RFC 6238 SHA-1 vector with a bounded clock window', () => {
    const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
    expect(verifyMfaCode(secret, '287082', 59_000)).toBe(true);
    expect(verifyMfaCode(secret, '287082', 59_000 + 60_000)).toBe(false);
    expect(verifyMfaCode(secret, 'not-six-digits', 59_000)).toBe(false);
  });

  it('generates a 160-bit Base32 secret and an encoded provisioning URI', () => {
    const secret = generateMfaSecret();
    expect(secret).toMatch(/^[A-Z2-7]{32}$/);
    const uri = mfaProvisioningUri('admin+security@example.ge', secret);
    expect(uri).toContain(`secret=${secret}`);
    expect(uri).toContain('admin%2Bsecurity%40example.ge');
  });
});

describe('authenticated secret encryption', () => {
  it('round-trips with HKDF v3 AES-GCM and rejects ciphertext tampering', () => {
    const encrypted = encryptSensitiveValue('sensitive-admin-secret');
    expect(encrypted).toMatch(/^v3:/);
    expect(decryptSensitiveValue(encrypted)).toBe('sensitive-admin-secret');

    const tampered = encrypted.slice(0, -1) + (encrypted.endsWith('0') ? '1' : '0');
    expect(() => decryptSensitiveValue(tampered)).toThrow();
  });

  it('remains backward-compatible with v2 AES-GCM and legacy AES-CBC formats', () => {
    const legacyKey = crypto.createHash('sha256').update(getApiKeyEncryptionSecret()).digest();

    // v2 AES-GCM
    const ivGcm = Buffer.alloc(12, 5);
    const gcmCipher = crypto.createCipheriv('aes-256-gcm', legacyKey, ivGcm);
    const gcmCt = Buffer.concat([gcmCipher.update('v2-secret', 'utf8'), gcmCipher.final()]);
    const v2Payload = `v2:${ivGcm.toString('hex')}:${gcmCipher.getAuthTag().toString('hex')}:${gcmCt.toString('hex')}`;
    expect(decryptSensitiveValue(v2Payload)).toBe('v2-secret');

    // Legacy AES-CBC
    const ivCbc = Buffer.alloc(16, 7);
    const cbcCipher = crypto.createCipheriv('aes-256-cbc', legacyKey, ivCbc);
    const cbcCt = cbcCipher.update('legacy-secret', 'utf8', 'hex') + cbcCipher.final('hex');
    expect(decryptSensitiveValue(`${ivCbc.toString('hex')}:${cbcCt}`)).toBe('legacy-secret');
  });

  it('derives distinct HKDF HMAC lookup keys per domain', () => {
    const k1 = deriveDomainHmacKey('google-sub');
    const k2 = deriveDomainHmacKey('biometric-template');
    expect(k1.equals(k2)).toBe(false);
    expect(computeLookupHmac('google-sub', 'sub-123')).not.toBe(
      computeLookupHmac('biometric-template', 'sub-123')
    );
  });
});

describe('admin password policy', () => {
  it('rejects short, common, identity-derived, and bcrypt-truncated passwords', () => {
    expect(validateAdminPassword('short')).toBeTruthy();
    expect(validateAdminPassword('administrator')).toBeTruthy();
    expect(validateAdminPassword('alice-safe-long-secret', 'alice@example.ge')).toBeTruthy();
    expect(validateAdminPassword('x'.repeat(73))).toBeTruthy();
  });

  it('accepts and hashes a strong password', async () => {
    const password = 'correct horse battery staple 2026';
    expect(validateAdminPassword(password, 'admin@example.ge')).toBeNull();
    expect(await hashAdminPassword(password)).toMatch(/^\$2[aby]\$/);
  });
});
