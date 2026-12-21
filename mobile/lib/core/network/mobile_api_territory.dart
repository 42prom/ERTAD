part of 'mobile_api_client.dart';

Future<Map<String, dynamic>> _territoryFetchCatalogue(
  MobileApiClient client,
) async {
  try {
    final res = await client._dio.get<Map<String, dynamic>>(
      '/mobile/territory/catalogue',
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<List<Map<String, dynamic>>> _territoryFetchDiscoverableOrganizations(
  MobileApiClient client,
) async {
  try {
    final res = await client._dio.get<Map<String, dynamic>>(
      '/mobile/territory/organizations',
    );
    final raw = (res.data?['items'] as List? ?? const []);
    return raw.whereType<Map>().map(Map<String, dynamic>.from).toList();
  } catch (e) {
    client._rethrow(e);
  }
}

Future<List<Map<String, dynamic>>> _territoryFetchPublishedGroups(
  MobileApiClient client, {
  required String organizationId,
  String? areaId,
}) async {
  try {
    final res = await client._dio.get<Map<String, dynamic>>(
      '/mobile/territory/groups',
      queryParameters: <String, dynamic>{
        'organizationId': organizationId,
        if (areaId != null && areaId.isNotEmpty) 'areaId': areaId,
      },
    );
    final raw = (res.data?['items'] as List? ?? const []);
    return raw.whereType<Map>().map(Map<String, dynamic>.from).toList();
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _territoryFetchMyGroups(
  MobileApiClient client, {
  required String organizationId,
}) async {
  try {
    final res = await client._dio.get<Map<String, dynamic>>(
      '/mobile/territory/my-groups',
      queryParameters: <String, dynamic>{'organizationId': organizationId},
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _territoryRequestGroupAdmission(
  MobileApiClient client, {
  required String organizationId,
  required String unitId,
  required String reason,
  String? idempotencyKey,
}) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/territory/admissions',
      data: <String, dynamic>{
        'organizationId': organizationId,
        'unitId': unitId,
        'key': idempotencyKey ?? client.newIdempotencyKey(),
        'reason': reason.trim(),
      },
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}

Future<Map<String, dynamic>> _territorySetPrimaryLocalGroup(
  MobileApiClient client, {
  required String organizationId,
  String? membershipId,
}) async {
  try {
    final res = await client._dio.post<Map<String, dynamic>>(
      '/mobile/territory/primary-group',
      data: <String, dynamic>{
        'organizationId': organizationId,
        'membershipId': membershipId,
      },
    );
    return Map<String, dynamic>.from(res.data ?? const {});
  } catch (e) {
    client._rethrow(e);
  }
}
