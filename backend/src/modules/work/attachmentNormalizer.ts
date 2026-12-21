import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import type { Request, Response } from 'express';
import { ReviewError } from '../governance/reviews';

export const MAX_MATERIAL_BYTES = 5 * 1024 * 1024;
export const MAX_VIDEO_BYTES = 25 * 1024 * 1024;

const MAX_CONCURRENT_WORKERS = 4;
const MAX_QUEUED_WORKERS = 16;
let inFlightWorkers = 0;
const waitQueue: Array<() => void> = [];

async function withWorkerSlot<T>(fn: () => Promise<T>): Promise<T> {
  if (inFlightWorkers >= MAX_CONCURRENT_WORKERS) {
    if (waitQueue.length >= MAX_QUEUED_WORKERS) {
      throw new ReviewError(503, 'MATERIAL_PROCESSOR_BUSY');
    }
    await new Promise<void>((accept, reject) => {
      const timer = setTimeout(() => {
        const idx = waitQueue.indexOf(grant);
        if (idx >= 0) waitQueue.splice(idx, 1);
        reject(new ReviewError(503, 'MATERIAL_PROCESSOR_BUSY'));
      }, 25000);
      const grant = () => {
        clearTimeout(timer);
        accept();
      };
      waitQueue.push(grant);
    });
  }
  inFlightWorkers += 1;
  try {
    return await fn();
  } finally {
    inFlightWorkers -= 1;
    const next = waitQueue.shift();
    if (next) next();
  }
}

export function isWebpBuffer(body: Buffer): boolean {
  return (
    body.length >= 12 &&
    body.subarray(0, 4).toString('ascii') === 'RIFF' &&
    body.subarray(8, 12).toString('ascii') === 'WEBP'
  );
}

export function materialFormat(body: unknown, type: string): 'image' | 'pdf' {
  if (!Buffer.isBuffer(body) || !body.length || body.length > MAX_MATERIAL_BYTES)
    throw new ReviewError(400, 'INVALID_MATERIAL_FILE');
  if (type === 'application/pdf' && body.subarray(0, 5).toString() === '%PDF-') return 'pdf';
  if (
    type === 'image/png' &&
    body.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))
  )
    return 'image';
  if (type === 'image/jpeg' && body[0] === 255 && body[1] === 216 && body[2] === 255)
    return 'image';
  if (type === 'image/webp' && isWebpBuffer(body)) return 'image';
  throw new ReviewError(400, 'INVALID_MATERIAL_FILE');
}

export function validateVideoMedia(body: unknown, type: string): 'video/mp4' | 'video/webm' {
  if (!Buffer.isBuffer(body) || body.length < 12 || body.length > MAX_VIDEO_BYTES) {
    throw new ReviewError(400, 'INVALID_MATERIAL_FILE');
  }
  if (
    (type === 'video/mp4' || type === 'video/quicktime') &&
    body.subarray(4, 8).toString('ascii') === 'ftyp'
  ) {
    return 'video/mp4';
  }
  if (
    type === 'video/webm' &&
    body.subarray(0, 4).equals(Buffer.from([0x1a, 0x45, 0xdf, 0xa3]))
  ) {
    return 'video/webm';
  }
  throw new ReviewError(400, 'INVALID_MATERIAL_FILE');
}

export function richMediaFormat(body: unknown, type: string): 'image' | 'pdf' | 'video' {
  if (type === 'video/mp4' || type === 'video/quicktime' || type === 'video/webm') {
    validateVideoMedia(body, type);
    return 'video';
  }
  return materialFormat(body, type);
}

function runWorker(body: Buffer, mode: 'image' | 'image_webp' | 'pdf', maxOutBytes: number): Promise<Buffer> {
  return withWorkerSlot(async () => {
    const worker = [
      resolve(dirname(process.argv[1] ?? '.'), 'attachment-worker.mjs'),
      resolve('backend/src/modules/work/attachment-worker.mjs'),
      resolve('src/modules/work/attachment-worker.mjs'),
    ].find(existsSync);
    if (!worker) throw new ReviewError(503, 'MATERIAL_PROCESSOR_UNAVAILABLE');
    return await new Promise<Buffer>((accept, reject) => {
      const child = spawn(
        process.execPath,
        [
          '--max-old-space-size=192',
          '--disallow-code-generation-from-strings',
          '--disable-proto=throw',
          worker,
          mode,
        ],
        {
          windowsHide: true,
          env: { SystemRoot: process.env.SystemRoot, PATH: process.env.PATH },
          stdio: ['pipe', 'pipe', 'ignore'],
        }
      );
      const chunks: Buffer[] = [];
      let size = 0,
        failed = false;
      const timer = setTimeout(() => {
        failed = true;
        child.kill();
      }, 20000);
      child.stdout.on('data', (chunk: Buffer) => {
        size += chunk.length;
        if (size > maxOutBytes) {
          failed = true;
          child.kill();
        } else chunks.push(chunk);
      });
      child.stdin.on('error', () => {
        failed = true;
      });
      child.on('error', () => {
        clearTimeout(timer);
        reject(new ReviewError(503, 'MATERIAL_PROCESSOR_UNAVAILABLE'));
      });
      child.on('close', (code) => {
        clearTimeout(timer);
        if (code !== 0 || failed || !size) reject(new ReviewError(400, 'INVALID_MATERIAL_FILE'));
        else accept(Buffer.concat(chunks));
      });
      child.stdin.end(body);
    });
  });
}

/** Process isolation and bounds, not an OS sandbox or antivirus verdict. */
export async function normalizeMaterial(body: Buffer, format: 'image' | 'pdf'): Promise<Buffer> {
  return runWorker(body, format, MAX_MATERIAL_BYTES);
}

/** Normalizes feed/channel photos into compact WebP and returns pixel dimensions. */
export async function normalizeMediaImageWebp(
  body: Buffer
): Promise<{ bytes: Buffer; width: number; height: number }> {
  const packed = await runWorker(body, 'image_webp', MAX_MATERIAL_BYTES + 8);
  if (packed.length <= 8) throw new ReviewError(400, 'INVALID_MATERIAL_FILE');
  const width = packed.readUInt32BE(0);
  const height = packed.readUInt32BE(4);
  const bytes = packed.subarray(8);
  if (!width || !height || !bytes.length) throw new ReviewError(400, 'INVALID_MATERIAL_FILE');
  return { bytes, width, height };
}

/** Sends image/PDF/video bytes with accurate MIME type and HTTP 206 byte-range streaming. */
export function sendRangeMediaResponse(
  req: Request,
  res: Response,
  file: { bytes: Buffer; mediaType: string }
): void {
  const total = file.bytes.length;
  const baseHeaders: Record<string, string | number> = {
    'Content-Type': file.mediaType,
    'Accept-Ranges': 'bytes',
    'Cache-Control': 'private, no-store',
    'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': "sandbox; default-src 'none'",
  };
  const rangeHeader = req.headers.range;
  if (rangeHeader) {
    const match = /^bytes=(\d+)-(\d*)$/i.exec(rangeHeader.trim());
    if (!match) {
      res.status(416).set({ ...baseHeaders, 'Content-Range': `bytes */${total}` }).end();
      return;
    }
    const start = Number(match[1]);
    const requestedEnd = match[2] ? Number(match[2]) : total - 1;
    const end = Math.min(requestedEnd, total - 1);
    if (!Number.isInteger(start) || !Number.isInteger(end) || start < 0 || start >= total || start > end) {
      res.status(416).set({ ...baseHeaders, 'Content-Range': `bytes */${total}` }).end();
      return;
    }
    const slice = file.bytes.subarray(start, end + 1);
    res
      .status(206)
      .set({
        ...baseHeaders,
        'Content-Range': `bytes ${start}-${end}/${total}`,
        'Content-Length': slice.length,
      })
      .send(slice);
    return;
  }
  res.set({ ...baseHeaders, 'Content-Length': total }).send(file.bytes);
}
