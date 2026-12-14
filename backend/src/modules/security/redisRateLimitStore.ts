import {
  MemoryStore,
  type ClientRateLimitInfo,
  type Options,
  type Store,
} from 'express-rate-limit';

export interface RedisRateLimitClient {
  readonly isReady: boolean;
  incr(key: string): Promise<number>;
  decr(key: string): Promise<number>;
  pExpire(key: string, milliseconds: number): Promise<unknown>;
  pTTL(key: string): Promise<number>;
  del(key: string): Promise<number>;
}

let sharedRedisClient: RedisRateLimitClient | undefined;

export function setRateLimitRedisClient(client: RedisRateLimitClient | undefined): void {
  sharedRedisClient = client;
}

export function getRateLimitRedisClient(): RedisRateLimitClient | undefined {
  return sharedRedisClient;
}

/**
 * Redis-backed express-rate-limit Store with automatic MemoryStore fallback
 * whenever Redis is disconnected, unavailable, or omitted (e.g. unit tests).
 */
export function createRedisRateLimitStore(
  redis?: RedisRateLimitClient,
  prefix = 'ertad:rl:'
): Store {
  const memoryFallback = new MemoryStore();
  let windowMs = 60_000;

  return {
    prefix,
    init(options: Options): void {
      windowMs = options.windowMs;
      memoryFallback.init(options);
    },
    async increment(key: string): Promise<ClientRateLimitInfo> {
      const client = redis ?? sharedRedisClient;
      if (!client?.isReady) {
        return memoryFallback.increment(key);
      }
      const namespacedKey = `${prefix}${key}`;
      try {
        const totalHits = await client.incr(namespacedKey);
        let ttlMs: number;
        if (totalHits === 1) {
          await client.pExpire(namespacedKey, windowMs);
          ttlMs = windowMs;
        } else {
          ttlMs = await client.pTTL(namespacedKey);
          if (ttlMs < 0) {
            await client.pExpire(namespacedKey, windowMs);
            ttlMs = windowMs;
          }
        }
        return {
          totalHits,
          resetTime: new Date(Date.now() + Math.max(0, ttlMs)),
        };
      } catch {
        return memoryFallback.increment(key);
      }
    },
    async decrement(key: string): Promise<void> {
      const client = redis ?? sharedRedisClient;
      if (!client?.isReady) {
        memoryFallback.decrement(key);
        return;
      }
      try {
        await client.decr(`${prefix}${key}`);
      } catch {
        memoryFallback.decrement(key);
      }
    },
    async resetKey(key: string): Promise<void> {
      const client = redis ?? sharedRedisClient;
      memoryFallback.resetKey(key);
      if (client?.isReady) {
        await client.del(`${prefix}${key}`).catch(() => {});
      }
    },
  };
}
