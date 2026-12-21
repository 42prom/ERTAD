part of 'mobile_api_client.dart';

Future<Map<String, dynamic>> _m4FetchStatus(
  MobileApiClient client, {
  String? deviceId,
}) async {
  try {
    final cleanId = deviceId?.trim() ?? '';
    final res = await client._dio.get<Map<String, dynamic>>(
      '/mobile/m4/status',
      queryParameters: cleanId.isNotEmpty
          ? <String, dynamic>{'deviceId': cleanId}
          : null,
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4RequestAttestationChallenge(
  MobileApiClient client,
  String platform,
) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/m4/attestation/challenge',
      data: <String, dynamic>{'platform': platform},
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4VerifyDeviceAttestation(
  MobileApiClient client, {
  required String platform,
  required String provider,
  required String deviceId,
  required String appId,
  required String nonce,
  required String token,
  int counter = 0,
}) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/m4/attestation/verify',
      data: <String, dynamic>{
        'platform': platform,
        'provider': provider,
        'deviceId': deviceId,
        'appId': appId,
        'nonce': nonce,
        'token': token,
        'counter': counter,
      },
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4FetchGoogleOidcConfig(
  MobileApiClient client,
) async {
  try {
    final res = await client._dio.get<Map<String, dynamic>>(
      '/mobile/m4/google/config',
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4BindGoogleIdentity(
  MobileApiClient client,
  String idToken, {
  String? emailHint,
  bool makePrimary = false,
}) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/m4/google/bind',
      data: <String, dynamic>{
        'idToken': idToken,
        if (emailHint != null && emailHint.trim().isNotEmpty)
          'emailHint': emailHint.trim(),
        if (makePrimary) 'makePrimary': true,
      },
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4RemoveGoogleAccount(
  MobileApiClient client,
  String accountId,
) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/m4/google/remove',
      data: <String, dynamic>{'accountId': accountId},
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4SetPrimaryGoogleAccount(
  MobileApiClient client,
  String accountId,
) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/m4/google/primary',
      data: <String, dynamic>{'accountId': accountId},
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4CompleteBiometricVerification(
  MobileApiClient client, {
  String? deviceId,
  required bool sodCscaVerified,
  required String citizenshipCountry,
  double? livenessScore,
  double? faceMatchScore,
  required String personSubjectKey,
  String documentKind = 'eid_card',
  String? biometricTemplate,
  String? docPortraitBase64,
  String? selfieBase64,
  String? documentNumber,
  String? personalNumber,
  String? legalName,
  String? dateOfBirth,
}) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/m4/biometric/complete',
      data: <String, dynamic>{
        'deviceId': ?deviceId,
        'sodCscaVerified': sodCscaVerified,
        'citizenshipCountry': citizenshipCountry,
        'livenessScore': ?livenessScore,
        'faceMatchScore': ?faceMatchScore,
        'personSubjectKey': personSubjectKey,
        'documentKind': documentKind,
        'biometricTemplate': ?biometricTemplate,
        'docPortraitBase64': ?docPortraitBase64,
        'selfieBase64': ?selfieBase64,
        if (documentNumber != null && documentNumber.trim().isNotEmpty)
          'documentNumber': documentNumber.trim(),
        if (personalNumber != null && personalNumber.trim().isNotEmpty)
          'personalNumber': personalNumber.trim(),
        if (legalName != null && legalName.trim().isNotEmpty)
          'legalName': legalName.trim(),
        if (dateOfBirth != null && dateOfBirth.trim().isNotEmpty)
          'dateOfBirth': dateOfBirth.trim(),
      },
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _m4ReauthBiometric(
  MobileApiClient client, {
  double? livenessScore,
  double? faceMatchScore,
  String? deviceId,
  String? platform,
  String? selfieBase64,
  String? attestationToken,
  String? attestationNonce,
  String? attestationProvider,
}) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/m4/biometric/reauth',
      data: <String, dynamic>{
        'livenessScore': ?livenessScore,
        'faceMatchScore': ?faceMatchScore,
        if (deviceId != null && deviceId.trim().isNotEmpty)
          'deviceId': deviceId.trim(),
        'platform': ?platform,
        if (selfieBase64 != null && selfieBase64.isNotEmpty)
          'selfieBase64': selfieBase64,
        if (attestationToken != null && attestationToken.isNotEmpty)
          'attestationToken': attestationToken,
        if (attestationNonce != null && attestationNonce.isNotEmpty)
          'attestationNonce': attestationNonce,
        'attestationProvider': ?attestationProvider,
      },
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}
