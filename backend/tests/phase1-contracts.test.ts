import express from 'express';
import request from 'supertest';

const mockRetryTx = jest.fn();

jest.mock('../src/db/client', () => ({
  retryDeadlockedTransaction: (fn: (client: unknown) => unknown) => mockRetryTx(fn),
  query: jest.fn(),
  getClient: jest.fn(),
  getPool: jest.fn(),
}));

jest.mock('../src/middleware/auth', () => ({
  requireAdmin: (req: express.Request, _res: express.Response, next: express.NextFunction) => {
    req.adminSession = {
      sessionId: '00000000-0000-4000-8000-000000000010',
      sessionTokenHash: 'tokhash',
      id: '00000000-0000-4000-8000-000000000001',
      email: 'member@ertad.local',
      role: 'observer',
      csrfTokenHash: 'csrfhash',
    };
    next();
  },
}));

import { readGoogleOidcPublicConfig } from '../src/modules/mobile/m4Auth';
import { createTerritoryRouter } from '../src/modules/organization/territory';

describe('Phase 1 contracts: Google OIDC webClientId & 0-org territory discovery', () => {
  beforeEach(() => {
    mockRetryTx.mockReset();
    delete process.env.GOOGLE_OIDC_CLIENT_ID;
    delete process.env.GOOGLE_OIDC_WEB_CLIENT_ID;
  });

  test('readGoogleOidcPublicConfig exposes webClientId alongside android/ios client IDs', async () => {
    mockRetryTx.mockImplementationOnce(async (fn) =>
      fn({
        query: async () => ({
          rows: [
            {
              cfg: {
                enabled: true,
                publicConfig: {
                  webClientId: 'web-client.apps.googleusercontent.com',
                  androidClientId: 'android-client.apps.googleusercontent.com',
                  iosClientId: 'ios-client.apps.googleusercontent.com',
                },
              },
            },
          ],
        }),
      })
    );

    const cfg = await readGoogleOidcPublicConfig();
    expect(cfg).toEqual({
      enabled: true,
      webClientId: 'web-client.apps.googleusercontent.com',
      androidClientId: 'android-client.apps.googleusercontent.com',
      iosClientId: 'ios-client.apps.googleusercontent.com',
    });
  });

  test('readGoogleOidcPublicConfig falls back to androidClientId when webClientId is omitted', async () => {
    mockRetryTx.mockImplementationOnce(async (fn) =>
      fn({
        query: async () => ({
          rows: [
            {
              cfg: {
                enabled: true,
                publicConfig: {
                  androidClientId: 'legacy-shared-web-client.apps.googleusercontent.com',
                },
              },
            },
          ],
        }),
      })
    );

    const cfg = await readGoogleOidcPublicConfig();
    expect(cfg.webClientId).toBe('legacy-shared-web-client.apps.googleusercontent.com');
  });

  test('GET /organizations discovers active joinable organizations for 0-org members', async () => {
    const querySpy = jest.fn().mockResolvedValue({
      rows: [
        {
          result: {
            items: [{ id: '11111111-1111-4111-8111-111111111111', name: 'ERTAD Civic', openGroupCount: 3 }],
          },
        },
      ],
    });
    mockRetryTx.mockImplementationOnce(async (fn) => fn({ query: querySpy }));

    const app = express();
    app.use('/territory', createTerritoryRouter());

    const res = await request(app).get('/territory/organizations').expect(200);
    expect(res.headers['cache-control']).toBe('no-store');
    expect(res.body.items).toEqual([
      { id: '11111111-1111-4111-8111-111111111111', name: 'ERTAD Civic', openGroupCount: 3 },
    ]);
    expect(querySpy).toHaveBeenCalledWith(
      'SELECT ertad.territory_discover_organizations($1, $2) AS result',
      ['00000000-0000-4000-8000-000000000010', 'tokhash']
    );
  });
});
