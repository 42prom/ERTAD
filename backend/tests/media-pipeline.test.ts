import { describe, expect, it } from '@jest/globals';
import type { Request, Response } from 'express';
import sharp from 'sharp';
import {
  MAX_VIDEO_BYTES,
  isWebpBuffer,
  normalizeMediaImageWebp,
  sendRangeMediaResponse,
  validateVideoMedia,
} from '../src/modules/work/attachmentNormalizer';

describe('Rich media normalizer and Range streaming', () => {
  it('optimizes 4 concurrent photos to WebP with pixel dimensions without busy locks', async () => {
    const sampleJpeg = await sharp({
      create: {
        width: 120,
        height: 80,
        channels: 3,
        background: { r: 30, g: 90, b: 200 },
      },
    })
      .jpeg({ quality: 90 })
      .toBuffer();

    const results = await Promise.all([
      normalizeMediaImageWebp(sampleJpeg),
      normalizeMediaImageWebp(sampleJpeg),
      normalizeMediaImageWebp(sampleJpeg),
      normalizeMediaImageWebp(sampleJpeg),
    ]);

    expect(results).toHaveLength(4);
    for (const out of results) {
      expect(out.width).toBe(120);
      expect(out.height).toBe(80);
      expect(isWebpBuffer(out.bytes)).toBe(true);
    }
  });

  it('validates MP4/WebM magic headers and rejects spoofed or oversized payloads', () => {
    const mp4 = Buffer.from([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6d, 0x70, 0x34, 0x32]);
    const webm = Buffer.from([0x1a, 0x45, 0xdf, 0xa3, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1f]);
    const spoofed = Buffer.from('not-a-real-video-payload-at-all');

    expect(validateVideoMedia(mp4, 'video/mp4')).toBe('video/mp4');
    expect(validateVideoMedia(mp4, 'video/quicktime')).toBe('video/mp4');
    expect(validateVideoMedia(webm, 'video/webm')).toBe('video/webm');
    expect(() => validateVideoMedia(spoofed, 'video/mp4')).toThrow();
    expect(() => validateVideoMedia(Buffer.alloc(MAX_VIDEO_BYTES + 1), 'video/mp4')).toThrow();
  });

  it('serves 200 full responses, 206 partial byte ranges, and 416 on invalid ranges', () => {
    const payload = Buffer.from('0123456789abcdef');
    const makeRes = () => {
      const state: { status: number; headers: Record<string, string | number>; body?: Buffer } = {
        status: 200,
        headers: {},
      };
      const res = {
        status(code: number) {
          state.status = code;
          return this;
        },
        set(headers: Record<string, string | number>) {
          Object.assign(state.headers, headers);
          return this;
        },
        send(body: Buffer) {
          state.body = body;
          return this;
        },
        end() {
          return this;
        },
      } as unknown as Response;
      return { state, res };
    };

    const full = makeRes();
    sendRangeMediaResponse({ headers: {} } as Request, full.res, {
      bytes: payload,
      mediaType: 'video/mp4',
    });
    expect(full.state.status).toBe(200);
    expect(full.state.headers['Content-Type']).toBe('video/mp4');
    expect(full.state.headers['Accept-Ranges']).toBe('bytes');
    expect(full.state.body?.equals(payload)).toBe(true);

    const partial = makeRes();
    sendRangeMediaResponse(
      { headers: { range: 'bytes=4-9' } } as unknown as Request,
      partial.res,
      { bytes: payload, mediaType: 'video/mp4' }
    );
    expect(partial.state.status).toBe(206);
    expect(partial.state.headers['Content-Range']).toBe('bytes 4-9/16');
    expect(partial.state.headers['Content-Length']).toBe(6);
    expect(partial.state.body?.toString()).toBe('456789');

    const bad = makeRes();
    sendRangeMediaResponse(
      { headers: { range: 'bytes=99-120' } } as unknown as Request,
      bad.res,
      { bytes: payload, mediaType: 'video/mp4' }
    );
    expect(bad.state.status).toBe(416);
    expect(bad.state.headers['Content-Range']).toBe('bytes */16');
  });
});
