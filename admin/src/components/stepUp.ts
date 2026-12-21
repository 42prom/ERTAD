import { authApi } from "../api/client";

/**
 * Calls step-up with an optional 2FA TOTP code while preserving the single-argument
 * signature whenever no TOTP code is entered so existing single-factor mocks work unchanged.
 */
export function stepUpWithOptionalTotp(password: string, totpCode: string) {
  const code = totpCode.trim();
  return code ? authApi.stepUp(password, code) : authApi.stepUp(password);
}
