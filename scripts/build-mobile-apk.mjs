import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT_DIR = fileURLToPath(new URL('../', import.meta.url));
const MOBILE_DIR = path.join(ROOT_DIR, 'mobile');
const LOCALHOST_NAMES = new Set([
  'localhost',
  '127.0.0.1',
  '::1',
  '[::1]',
  '10.0.2.2',
  '0.0.0.0',
]);

function normalizeApiUrl(rawValue, { requireHttps, rejectLoopback, appendApiV1IfRoot }) {
  const trimmed = String(rawValue ?? '').trim();
  if (!trimmed) {
    throw new Error('Missing API URL.');
  }
  let parsed;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new Error(`Invalid URL: ${trimmed}`);
  }
  if (requireHttps && parsed.protocol !== 'https:') {
    throw new Error(`HTTPS is required for remote/release builds (got ${parsed.protocol}).`);
  }
  if (rejectLoopback && LOCALHOST_NAMES.has(parsed.hostname.toLowerCase())) {
    throw new Error(`Loopback/emulator host is not allowed for release builds: ${parsed.hostname}`);
  }
  const cleanUrl = parsed.toString().replace(/\/+$/, '');
  if (appendApiV1IfRoot && (parsed.pathname === '/' || parsed.pathname === '')) {
    return `${cleanUrl}/api/v1`;
  }
  return cleanUrl;
}

function readOptionValue(argv, flag) {
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (token === flag && i + 1 < argv.length) {
      return argv[i + 1];
    }
    if (token.startsWith(`${flag}=`)) {
      return token.slice(flag.length + 1);
    }
  }
  return '';
}

/**
 * Resolves the safe `flutter build` invocation arguments for `--tunnel`, `--local`, `--release`, or `--test-aab`.
 */
export function resolveMobileBuildArgs(argv, env = process.env) {
  const hasTunnel = argv.includes('--tunnel');
  const hasLocal = argv.includes('--local');
  const hasRelease = argv.includes('--release');
  const hasTestAab = argv.includes('--test-aab');
  const selectedModes = [hasTunnel, hasLocal, hasRelease, hasTestAab].filter(Boolean).length;

  if (selectedModes !== 1) {
    throw new Error(
      'Specify exactly one build mode: --tunnel, --local, --test-aab, or --release --api-url=https://<host>/api/v1'
    );
  }

  if (hasTunnel) {
    const rawOrigin = String(env.ERTAD_TUNNEL_ORIGIN ?? '').trim();
    if (!rawOrigin) {
      throw new Error(
        'Missing ERTAD_TUNNEL_ORIGIN in environment/.env. Configure Cloudflare Tunnel first or use --local.'
      );
    }
    const parsedOrigin = new URL(
      normalizeApiUrl(rawOrigin, {
        requireHttps: true,
        rejectLoopback: true,
        appendApiV1IfRoot: false,
      })
    );
    const apiBaseUrl = `${parsedOrigin.origin}/api/v1`;
    return {
      mode: 'tunnel',
      apiBaseUrl,
      args: [
        'build',
        'apk',
        '--debug',
        '--dart-define=ERTAD_DEV_WORKSPACE=true',
        `--dart-define=API_BASE_URL=${apiBaseUrl}`,
      ],
    };
  }

  if (hasLocal) {
    const port = Number(env.ERTAD_API_PORT ?? '13000');
    if (!Number.isInteger(port) || port < 1024 || port > 65535) {
      throw new Error(`Invalid ERTAD_API_PORT: ${env.ERTAD_API_PORT}`);
    }
    const apiBaseUrl = `http://127.0.0.1:${port}/api/v1`;
    return {
      mode: 'local',
      apiBaseUrl,
      args: [
        'build',
        'apk',
        '--debug',
        '--dart-define=ERTAD_DEV_WORKSPACE=true',
        `--dart-define=API_BASE_URL=${apiBaseUrl}`,
      ],
    };
  }

  if (hasTestAab) {
    const rawOrigin = String(env.ERTAD_TUNNEL_ORIGIN ?? '').trim();
    if (!rawOrigin) {
      throw new Error(
        'Missing ERTAD_TUNNEL_ORIGIN in environment/.env. Configure Cloudflare Tunnel first.'
      );
    }
    const parsedOrigin = new URL(
      normalizeApiUrl(rawOrigin, {
        requireHttps: true,
        rejectLoopback: true,
        appendApiV1IfRoot: false,
      })
    );
    const projectNumber = String(env.PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER ?? '').trim();
    if (!/^[1-9]\d*$/.test(projectNumber)) {
      throw new Error(
        'Missing or invalid PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER in environment/.env.'
      );
    }
    const apiBaseUrl = `${parsedOrigin.origin}/api/v1`;
    return {
      mode: 'test-aab',
      apiBaseUrl,
      projectNumber,
      args: [
        'build',
        'appbundle',
        '--release',
        '--no-pub',
        `--dart-define=API_BASE_URL=${apiBaseUrl}`,
      ],
    };
  }

  const rawReleaseUrl = readOptionValue(argv, '--api-url');
  if (!rawReleaseUrl) {
    throw new Error('Release builds require --api-url=https://<production-host>/api/v1');
  }
  const apiBaseUrl = normalizeApiUrl(rawReleaseUrl, {
    requireHttps: true,
    rejectLoopback: true,
    appendApiV1IfRoot: true,
  });
  return {
    mode: 'release',
    apiBaseUrl,
    args: [
      'build',
      'appbundle',
      '--release',
      '--dart-define=FLAVOR=prod',
      `--dart-define=API_BASE_URL=${apiBaseUrl}`,
    ],
  };
}

function runFlutter(args, env = process.env) {
  const res =
    process.platform === 'win32'
      ? spawnSync('cmd.exe', ['/d', '/s', '/c', 'flutter', ...args], {
          cwd: MOBILE_DIR,
          stdio: 'inherit',
          windowsHide: true,
          env,
        })
      : spawnSync('flutter', args, {
          cwd: MOBILE_DIR,
          stdio: 'inherit',
          env,
        });

  if (res.error) {
    throw res.error;
  }
  if ((res.status ?? 1) !== 0) {
    process.exit(res.status ?? 1);
  }
}

function resolveAndMaybeUpdatePubspecVersion(argv) {
  const pubspecPath = path.join(MOBILE_DIR, 'pubspec.yaml');
  const raw = readFileSync(pubspecPath, 'utf8');
  const match = raw.match(/^version:\s*([0-9]+\.[0-9]+\.[0-9]+\+[0-9]+)\s*$/m);
  if (!match) {
    throw new Error('Could not find version: X.Y.Z+N in mobile/pubspec.yaml');
  }
  let version = match[1];
  const explicitVersion = readOptionValue(argv, '--version');
  const shouldBump = argv.includes('--bump');

  if (explicitVersion && shouldBump) {
    throw new Error('Specify either --version=X.Y.Z+N or --bump, not both.');
  }
  if (explicitVersion) {
    if (!/^\d+\.\d+\.\d+\+\d+$/.test(explicitVersion)) {
      throw new Error(`Invalid --version format "${explicitVersion}" (expected X.Y.Z+N).`);
    }
    version = explicitVersion;
  } else if (shouldBump) {
    const [sem, buildStr] = version.split('+');
    const [maj, min, pat] = sem.split('.').map(Number);
    version = `${maj}.${min}.${pat + 1}+${Number(buildStr) + 1}`;
  }

  if (version !== match[1]) {
    const updated = raw.replace(
      /^version:\s*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+\s*$/m,
      `version: ${version}`
    );
    writeFileSync(pubspecPath, updated, 'utf8');
    console.log(`[mobile-build] updated mobile/pubspec.yaml version: ${match[1]} -> ${version}`);
  }
  return version;
}

function main() {
  const envPath = path.join(ROOT_DIR, '.env');
  if (existsSync(envPath) && typeof process.loadEnvFile === 'function') {
    try {
      process.loadEnvFile(envPath);
    } catch {
      // Ignore if already loaded or unreadable; resolveMobileBuildArgs validates required keys.
    }
  }

  const argv = process.argv.slice(2);
  const spec = resolveMobileBuildArgs(argv, process.env);
  console.log(`[mobile-build] mode=${spec.mode} API_BASE_URL=${spec.apiBaseUrl}`);

  if (spec.mode === 'test-aab') {
    const keyPropsPath = path.join(MOBILE_DIR, 'android', 'key.properties');
    const googleServicesPath = path.join(MOBILE_DIR, 'android', 'app', 'google-services.json');
    if (!existsSync(keyPropsPath)) {
      throw new Error(`Missing signing config: ${keyPropsPath}`);
    }
    if (!existsSync(googleServicesPath)) {
      throw new Error(`Missing Firebase config: ${googleServicesPath}`);
    }
    const version = resolveAndMaybeUpdatePubspecVersion(argv);
    console.log(`[mobile-build] test.ertad version=${version} cloudProject=${spec.projectNumber}`);
    runFlutter(['pub', 'get', '--offline']);

    const registrantPath = path.join(
      MOBILE_DIR,
      'android',
      'app',
      'src',
      'main',
      'java',
      'io',
      'flutter',
      'plugins',
      'GeneratedPluginRegistrant.java'
    );
    if (existsSync(registrantPath)) {
      rmSync(registrantPath, { force: true });
    }

    runFlutter(spec.args, {
      ...process.env,
      PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER: spec.projectNumber,
    });

    const builtAab = path.join(
      MOBILE_DIR,
      'build',
      'app',
      'outputs',
      'bundle',
      'release',
      'app-release.aab'
    );
    const releasesDir = path.join(ROOT_DIR, '.local', 'releases');
    mkdirSync(releasesDir, { recursive: true });
    const archivedAab = path.join(releasesDir, `test.ertad-v${version}.aab`);
    copyFileSync(builtAab, archivedAab);
    const sizeMb = (statSync(archivedAab).size / (1024 * 1024)).toFixed(2);
    console.log(`[mobile-build] archived AAB (${sizeMb} MB): ${archivedAab}`);
    return;
  }

  if (spec.mode === 'release') {
    const projectNumber = (process.env.PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER ?? '').trim();
    if (!/^\d{6,20}$/.test(projectNumber)) {
      throw new Error(
        'Missing or invalid PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER for release AppBundle build.'
      );
    }
    const keyPropsPath = path.join(MOBILE_DIR, 'android', 'key.properties');
    const googleServicesPath = path.join(MOBILE_DIR, 'android', 'app', 'google-services.json');
    if (!existsSync(keyPropsPath)) {
      throw new Error(`Missing signing config: ${keyPropsPath}`);
    }
    if (!existsSync(googleServicesPath)) {
      throw new Error(`Missing Firebase config: ${googleServicesPath}`);
    }
    runFlutter(spec.args, {
      ...process.env,
      PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER: projectNumber,
    });
    return;
  }

  runFlutter(spec.args);
}

const isEntrypoint =
  typeof process.argv[1] === 'string' &&
  import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href;

if (isEntrypoint) {
  main();
}
