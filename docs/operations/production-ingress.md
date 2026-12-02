# Production Ingress & Process Topology

In local development, `npm run dev` runs Vite with hot reload (`admin/networkIngress.ts`) and embedded background loops. Production deployments must **never** expose Vite or run background delivery loops inside HTTP API workers.

## Recommended Process Split

1. **Ingress (`admin/Dockerfile` / `admin/nginx.conf`):**
   - Serves the static Vite-built Admin SPA (`dist/`) on `:15173` without Vite middleware.
   - Proxies `/api/` and `/health/` to `backend:13000`.
   - Configures unbuffered HTTP/1.1 SSE streaming on `/api/v1/(admin|mobile)/stream` (`proxy_buffering off`, `proxy_read_timeout 3600s`) and a bounded `4m` body cap on `/api/v1/mobile/m4/biometric/`.
   - Production Cloudflare Tunnel routes directly to Nginx (`http://127.0.0.1:15173`) or your hardened reverse proxy rather than a Vite dev ingress port.

2. **Stateless API Process (`node backend/dist/index.js`):**
   - Required production gates enforced fail-closed by `readConfig()`:
     - `NODE_ENV=production`
     - `ERTAD_PRODUCTION_READY=true`
     - `WEB_ORIGIN=https://<your-domain>`
     - Distinct `API_KEY_ENCRYPTION_SECRET` and `HMAC_LOOKUP_SECRET` (each >= 32 characters)
     - Local dev bypasses (`ERTAD_LOCAL_ADMIN`, `ERTAD_WEB_DEMO`, `ERTAD_ALLOW_DEV_ATTESTATION`, `ERTAD_ALLOW_SYNTHETIC_BIOMETRIC`) forbidden (`!= 'true'`).
   - Automatically requires MFA on admin logins and omits `/api/v1/admin/demo/*` and `/api/v1/mobile/dev/*`.
   - Sets `ERTAD_RUN_EMBEDDED_WORKERS=false` (default in production) so horizontal API scaling does not duplicate scheduled mail/push ticks.

3. **Dedicated Background Worker (`node backend/dist/worker.js`):**
   - Runs `startSecurityMailWorker` and `startNotificationDispatcher` (`SKIP LOCKED` claims in PostgreSQL) independently from HTTP request latencies and terminates gracefully on `SIGTERM`/`SIGINT`.
