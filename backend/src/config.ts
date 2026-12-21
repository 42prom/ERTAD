export function readConfig(env: NodeJS.ProcessEnv = process.env) {
  const mode = env.NODE_ENV ?? 'development';
  if (!['development', 'test', 'production'].includes(mode)) {
    throw new Error('Invalid NODE_ENV: expected development, test, or production.');
  }
  const isProd = mode === 'production';

  // Bootstrap belongs to the offline installer; never activate it on the API host.
  for (const flag of ['BYPASS_ADMIN_AUTH', 'ALLOW_MOCK_LOGIN', 'DEV_AUTH_BYPASS', 'ERTAD_BOOTSTRAP_MODE']) {
    if (env[flag] && env[flag] !== 'false') throw new Error(`${flag} is forbidden`);
  }

  const port = Number(env.PORT ?? 13000);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PORT');
  for (const name of ['DATABASE_URL', 'REDIS_URL', 'STORAGE_HEALTH_URL', 'WEB_ORIGIN']) {
    if (!env[name]) throw new Error(`${name} is required`);
  }

  const origin = new URL(env.WEB_ORIGIN!);
  if (!['http:', 'https:'].includes(origin.protocol) || origin.origin !== env.WEB_ORIGIN) {
    throw new Error('WEB_ORIGIN must be an exact HTTP origin');
  }

  if (isProd) {
    if (env.ERTAD_PRODUCTION_READY !== 'true') {
      throw new Error('Production deployment requires ERTAD_PRODUCTION_READY=true.');
    }
    for (const devFlag of [
      'ERTAD_LOCAL_ADMIN',
      'ERTAD_WEB_DEMO',
      'ERTAD_ALLOW_DEV_ATTESTATION',
      'ERTAD_ALLOW_SYNTHETIC_BIOMETRIC',
    ]) {
      if (env[devFlag] === 'true') {
        throw new Error(`${devFlag} is forbidden in production`);
      }
    }
    if (env.ERTAD_ENFORCE_MOBILE_BIOMETRIC === 'false') {
      throw new Error('ERTAD_ENFORCE_MOBILE_BIOMETRIC=false is forbidden in production');
    }
    if (origin.protocol !== 'https:') {
      throw new Error('Production WEB_ORIGIN must use HTTPS');
    }
    if (!env.API_KEY_ENCRYPTION_SECRET || env.API_KEY_ENCRYPTION_SECRET.length < 32) {
      throw new Error('API_KEY_ENCRYPTION_SECRET (>= 32 chars) is required in production');
    }
    if (!env.HMAC_LOOKUP_SECRET || env.HMAC_LOOKUP_SECRET.length < 32) {
      throw new Error('HMAC_LOOKUP_SECRET (>= 32 chars) is required in production');
    }
    if (env.HMAC_LOOKUP_SECRET === env.API_KEY_ENCRYPTION_SECRET) {
      throw new Error('HMAC_LOOKUP_SECRET must differ from API_KEY_ENCRYPTION_SECRET in production');
    }
    if (
      env.ERTAD_NETWORK_CONTROL === 'true' &&
      (!env.ERTAD_PROXY_SECRET ||
        env.ERTAD_PROXY_SECRET.length < 32 ||
        !env.ERTAD_NETWORK_IP_KEY ||
        env.ERTAD_NETWORK_IP_KEY.length < 32)
    ) {
      throw new Error('Network control requires independent 32+ char proxy and IP keys');
    }
  } else {
    if (
      env.ERTAD_NETWORK_CONTROL === 'true' &&
      (env.ERTAD_LOCAL_ADMIN !== 'true' ||
        !env.ERTAD_PROXY_SECRET ||
        env.ERTAD_PROXY_SECRET.length < 32 ||
        !env.ERTAD_NETWORK_IP_KEY ||
        env.ERTAD_NETWORK_IP_KEY.length < 32)
    ) {
      throw new Error('Network control requires local administration and independent private keys');
    }
    if (env.ERTAD_WEB_DEMO === 'true' && env.ERTAD_LOCAL_ADMIN !== 'true') {
      throw new Error('Web demo requires local administrator mode');
    }
    if (env.ERTAD_LOCAL_ADMIN === 'true') {
      if (!['localhost', '127.0.0.1'].includes(origin.hostname)) {
        throw new Error('Local admin requires a loopback web origin');
      }
      if (
        env.ERTAD_DOCKER_PRIVATE_NET !== 'true' &&
        !['127.0.0.1', 'localhost', '::1'].includes(env.HOST ?? '127.0.0.1')
      ) {
        throw new Error('Local admin requires a loopback API listener');
      }
      if (!env.API_KEY_ENCRYPTION_SECRET || env.API_KEY_ENCRYPTION_SECRET.length < 32) {
        throw new Error('Local admin encryption key is required');
      }
    }
  }

  let trustProxy: number | false = isProd ? 1 : false;
  if (env.TRUST_PROXY_HOPS !== undefined && env.TRUST_PROXY_HOPS !== '') {
    const hops = Number(env.TRUST_PROXY_HOPS);
    if (!Number.isInteger(hops) || hops < 0 || hops > 10) {
      throw new Error('Invalid TRUST_PROXY_HOPS');
    }
    trustProxy = hops === 0 ? false : hops;
  }

  const enableAdminApi = isProd || env.ERTAD_LOCAL_ADMIN === 'true';
  const enableMobileApi = isProd || env.ERTAD_LOCAL_ADMIN === 'true';
  const runEmbeddedWorkers =
    env.ERTAD_RUN_EMBEDDED_WORKERS !== undefined
      ? env.ERTAD_RUN_EMBEDDED_WORKERS === 'true'
      : !isProd && env.ERTAD_LOCAL_ADMIN === 'true';

  return {
    mode,
    port,
    host: env.HOST ?? (isProd ? '0.0.0.0' : '127.0.0.1'),
    trustProxy,
    databaseUrl: env.DATABASE_URL!,
    redisUrl: env.REDIS_URL!,
    storageHealthUrl: env.STORAGE_HEALTH_URL!,
    webOrigin: origin.origin,
    enableAdminApi,
    enableMobileApi,
    runEmbeddedWorkers,
  };
}
