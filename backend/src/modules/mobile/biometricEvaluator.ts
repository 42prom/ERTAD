import { decryptSensitiveValue } from '../../services/secretEncryption';

export function cosineSimilarity(a: number[], b: number[]): number {
  if (a.length === 0 || a.length !== b.length) return 0;
  let dot = 0;
  let normA = 0;
  let normB = 0;
  for (let i = 0; i < a.length; i += 1) {
    const x = a[i];
    const y = b[i];
    if (!Number.isFinite(x) || !Number.isFinite(y)) return 0;
    dot += x * y;
    normA += x * x;
    normB += y * y;
  }
  if (normA <= 0 || normB <= 0) return 0;
  return Math.max(0, dot / (Math.sqrt(normA) * Math.sqrt(normB)));
}

export async function evaluateInHouseFaceMatch(
  selfieBase64: string,
  docPortraitBase64: string
): Promise<{
  evaluated: boolean;
  score?: number;
  livenessScore?: number;
  embedding2?: number[];
  error?: string;
}> {
  const cleanSelfie = selfieBase64.trim().replace(/^data:image\/[a-zA-Z0-9.+-]+;base64,/, '');
  const cleanDoc = docPortraitBase64.trim().replace(/^data:image\/[a-zA-Z0-9.+-]+;base64,/, '');
  if (cleanSelfie.length < 128 || cleanDoc.length < 128) {
    return { evaluated: false };
  }
  const urls = [
    process.env.BIOMETRIC_SERVICE_URL?.trim(),
    ...(process.env.NODE_ENV !== 'production' ? ['http://127.0.0.1:18000'] : []),
  ].filter((u): u is string => Boolean(u));

  const serviceToken = process.env.BIOMETRIC_SERVICE_TOKEN?.trim();
  const headers: Record<string, string> = { 'Content-Type': 'application/json' };
  if (serviceToken) {
    headers['Authorization'] = `Bearer ${serviceToken}`;
    headers['X-Biometric-Token'] = serviceToken;
  }

  for (const baseUrl of urls) {
    try {
      const res = await fetch(`${baseUrl.replace(/\/$/, '')}/verify-normalized`, {
        method: 'POST',
        headers,
        body: JSON.stringify({
          image1_base64: cleanSelfie,
          image2_base64: cleanDoc,
          normalize: true,
        }),
        signal: AbortSignal.timeout(6000),
      });
      if (!res.ok) continue;
      const body = (await res.json()) as {
        score?: number;
        liveness_score?: number;
        error?: string;
        faces_detected?: number[];
        embedding2?: number[];
      };
      if (body.error) {
        return { evaluated: true, score: 0, livenessScore: 0, error: body.error };
      }
      if (
        Array.isArray(body.faces_detected) &&
        (body.faces_detected[0] === 0 || body.faces_detected[1] === 0)
      ) {
        return { evaluated: true, score: 0, livenessScore: 0, error: 'FACE_NOT_DETECTED' };
      }
      if (typeof body.score === 'number' && Number.isFinite(body.score)) {
        const clamped = Math.max(0, Math.min(0.999, Number(body.score.toFixed(3))));
        const livenessScore =
          typeof body.liveness_score === 'number' && Number.isFinite(body.liveness_score)
            ? Math.max(0, Math.min(0.999, Number(body.liveness_score.toFixed(3))))
            : undefined;
        const embedding2 = Array.isArray(body.embedding2)
          ? body.embedding2.filter((v) => typeof v === 'number' && Number.isFinite(v))
          : undefined;
        return {
          evaluated: true,
          score: clamped,
          livenessScore,
          embedding2: embedding2 && embedding2.length >= 128 ? embedding2 : undefined,
        };
      }
    } catch {
      // Try next local biometric endpoint
    }
  }
  return { evaluated: false };
}

export async function findDuplicatePeerFace(
  targetEmbedding: number[],
  peers: Array<{ memberId: string; faceEmbeddingCipher: string }>,
  threshold = 0.5,
  decrypt: (cipher: string) => string = decryptSensitiveValue
): Promise<string | null> {
  const CHUNK_SIZE = 50;
  for (let i = 0; i < peers.length; i++) {
    if (i > 0 && i % CHUNK_SIZE === 0) {
      await new Promise<void>((resolve) => setImmediate(resolve));
    }
    const peer = peers[i];
    try {
      const dec = decrypt(peer.faceEmbeddingCipher);
      const peerEmb = JSON.parse(dec) as unknown;
      if (
        Array.isArray(peerEmb) &&
        cosineSimilarity(targetEmbedding, peerEmb as number[]) >= threshold
      ) {
        return peer.memberId;
      }
    } catch {
      // Skip malformed or unreadable historical cipher payloads.
    }
  }
  return null;
}

export const isSyntheticBiometricAllowed = (): boolean =>
  process.env.NODE_ENV !== 'production' && process.env.ERTAD_ALLOW_SYNTHETIC_BIOMETRIC === 'true';

export const isDevAttestationAllowed = (): boolean =>
  process.env.NODE_ENV !== 'production' && process.env.ERTAD_ALLOW_DEV_ATTESTATION === 'true';
