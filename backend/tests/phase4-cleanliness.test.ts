import { readdirSync } from 'node:fs';
import { resolve } from 'node:path';
import {
  BASE_REQUIRED_MIGRATIONS,
  FULL_REQUIRED_MIGRATIONS,
} from '../src/db/requiredMigrations';
import { maskEmail } from '../src/modules/mobile/googleOidc';
import {
  cosineSimilarity,
  findDuplicatePeerFace,
} from '../src/modules/mobile/biometricEvaluator';

describe('Phase 4 architectural cleanliness & readiness gate', () => {
  it('FULL_REQUIRED_MIGRATIONS matches every SQL file in backend/db/foundation', () => {
    const foundationDir = resolve(__dirname, '..', 'db', 'foundation');
    const diskFiles = readdirSync(foundationDir)
      .filter((f) => f.endsWith('.sql'))
      .sort();

    expect([...BASE_REQUIRED_MIGRATIONS]).toEqual(['0001_foundation.sql']);
    expect([...FULL_REQUIRED_MIGRATIONS]).toEqual(diskFiles);
    expect(FULL_REQUIRED_MIGRATIONS).toContain('0082_flagship_messaging_and_private_rooms.sql');
    expect(FULL_REQUIRED_MIGRATIONS).toContain('0095_phase2_security_and_refresh.sql');
    expect(FULL_REQUIRED_MIGRATIONS).toContain('0096_phase3_concurrency_and_lock_scope.sql');
    expect(FULL_REQUIRED_MIGRATIONS).toContain('0097_default_anonymous_floor_two.sql');
    expect(FULL_REQUIRED_MIGRATIONS).toContain('0098_civic_feed_and_ranking.sql');
    expect(FULL_REQUIRED_MIGRATIONS).toContain('0099_civic_feed_notifications.sql');
  });

  it('biometricEvaluator detects duplicate peer embeddings above cosine threshold cleanly', async () => {
    const embA = Array.from({ length: 128 }, (_, i) => (i === 0 ? 1 : 0));
    const embB = Array.from({ length: 128 }, (_, i) => (i === 1 ? 1 : 0));
    const decryptStub = (cipher: string) => cipher;

    expect(cosineSimilarity(embA, embA)).toBeCloseTo(1, 5);
    expect(cosineSimilarity(embA, embB)).toBe(0);

    const dup = await findDuplicatePeerFace(
      embA,
      [
        { memberId: 'member-distinct', faceEmbeddingCipher: JSON.stringify(embB) },
        { memberId: 'member-dup', faceEmbeddingCipher: JSON.stringify(embA) },
      ],
      0.5,
      decryptStub
    );
    expect(dup).toBe('member-dup');

    const clean = await findDuplicatePeerFace(
      embA,
      [{ memberId: 'member-distinct', faceEmbeddingCipher: JSON.stringify(embB) }],
      0.5,
      decryptStub
    );
    expect(clean).toBeNull();
  });

  it('googleOidc maskEmail masks local-part safely', () => {
    expect(maskEmail('Mikheili@Example.GE')).toBe('mi***@example.ge');
    expect(maskEmail('invalid')).toBe('');
  });
});
