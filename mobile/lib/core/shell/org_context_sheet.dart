import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/verification_models.dart';
import '../../screens/enrollment/intro_screen.dart';
import '../../screens/enrollment/liveness_screen.dart';
import '../../services/localization_service.dart';
import '../../services/storage_service.dart';
import '../../widgets/region_selection_sheet.dart';
import '../../widgets/territory_admission_sheet.dart';
import '../feedback/ertad_feedback.dart';
import '../state/shell_providers.dart';
import '../theme/ertad_theme.dart';
import '../widgets/ertad_ui.dart';
import 'shell_l10n.dart';

/// Opens the clean, icon-driven My Profile modal sheet.
Future<void> showOrgContextSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const OrgContextSheet(),
  );
}

class OrgContextSheet extends ConsumerStatefulWidget {
  const OrgContextSheet({super.key});

  @override
  ConsumerState<OrgContextSheet> createState() => _OrgContextSheetState();
}

class _OrgContextSheetState extends ConsumerState<OrgContextSheet> {
  String? _localFullName;
  String? _localBirthDate;
  String? _localRegionCode;
  String? _localPhone;
  String? _loadedMemberNs;
  String? _installationId;

  @override
  void initState() {
    super.initState();
    _loadLocalIdentity();
  }

  Future<void> _loadLocalIdentity({String? memberNs}) async {
    try {
      final storage = StorageService();
      final ns = memberNs ?? ref.read(shellSessionProvider).memberNamespace;
      final installId = await storage.getOrCreateInstallationId();
      final first = (await storage.getFirstName() ?? '').trim();
      final last = (await storage.getLastName() ?? '').trim();
      final dob = await storage.getBirthDate();
      final regionCode = await storage.getMemberRegionCode(ns);
      final phone = await storage.getMemberPhone(ns);
      if (!mounted) return;
      final fullName = [first, last].where((s) => s.isNotEmpty).join(' ');
      String? dobFormatted;
      if (dob != null) {
        final dd = dob.day.toString().padLeft(2, '0');
        final mm = dob.month.toString().padLeft(2, '0');
        dobFormatted = '$dd.$mm.${dob.year}';
      }
      setState(() {
        _loadedMemberNs = ns;
        _installationId = installId;
        _localFullName = fullName.isNotEmpty ? fullName : null;
        _localBirthDate = dobFormatted;
        _localRegionCode = (regionCode != null && regionCode.isNotEmpty)
            ? regionCode
            : null;
        _localPhone = (phone != null && phone.isNotEmpty) ? phone : null;
      });
    } catch (_) {
      // Local on-device identity enrichment is best-effort only.
    }
  }

  static bool _matchesPhoneHint(String fullPhone, String hint) {
    if (hint.trim().isEmpty) return true;
    final fullDigits = fullPhone.replaceAll(RegExp(r'[^0-9]'), '');
    final hintDigits = hint.replaceAll(RegExp(r'[^0-9]'), '');
    if (fullDigits.isEmpty) return false;
    if (hintDigits.length < 2) return true;
    return fullDigits.endsWith(hintDigits.substring(hintDigits.length - 2));
  }

  static String _formatPhoneDisplay(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (raw.trim().startsWith('+995') && digits.length == 12) {
      final local = digits.substring(3);
      return '+995 ${local.substring(0, 3)} ${local.substring(3, 5)} ${local.substring(5, 7)} ${local.substring(7, 9)}';
    }
    return raw.trim();
  }

  Future<void> _pickRegion(String? currentRegionCode) async {
    HapticFeedback.selectionClick();
    final selected = await showModalBottomSheet<Region>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => RegionSelectionSheet(selectedCode: currentRegionCode),
    );
    if (selected == null || !mounted) return;
    try {
      await ref
          .read(shellSessionProvider.notifier)
          .updateMemberRegion(regionCode: selected.code);
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() => _localRegionCode = selected.code);
      ref
          .read(ertadFeedbackProvider.notifier)
          .showSuccess(
            shellTr(
              context,
              'profile_region_saved',
              fallback: 'Region saved',
            ),
          );
    } catch (err) {
      if (!mounted) return;
      ref.read(ertadFeedbackProvider.notifier).showError(err);
    }
  }

  Future<void> _editPhoneDialog({
    required bool hasPhone,
    String? initialPhone,
    required String phoneHint,
  }) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CountryPhoneSheet(
        hasPhone: hasPhone,
        initialPhone: initialPhone,
        phoneHint: phoneHint,
      ),
    );
    if (!mounted || action == null) return;
    try {
      if (action == '__CLEAR__') {
        await ref
            .read(shellSessionProvider.notifier)
            .updateMemberPhone(clear: true);
        if (!mounted) return;
        HapticFeedback.lightImpact();
        setState(() => _localPhone = null);
        ref
            .read(ertadFeedbackProvider.notifier)
            .showSuccess(
              shellTr(
                context,
                'profile_phone_cleared',
                fallback: 'Phone number removed',
              ),
            );
      } else if (action.length >= 8) {
        await ref
            .read(shellSessionProvider.notifier)
            .updateMemberPhone(phone: action);
        if (!mounted) return;
        HapticFeedback.lightImpact();
        setState(() => _localPhone = action);
        ref
            .read(ertadFeedbackProvider.notifier)
            .showSuccess(
              shellTr(
                context,
                'profile_phone_saved',
                fallback: 'Phone number saved',
              ),
            );
      } else {
        ref
            .read(ertadFeedbackProvider.notifier)
            .showWarning(
              shellTr(
                context,
                'profile_phone_error',
                fallback: 'Please enter a valid phone number',
              ),
            );
      }
    } catch (_) {
      if (!mounted) return;
      ref
          .read(ertadFeedbackProvider.notifier)
          .showWarning(
            shellTr(
              context,
              'profile_phone_error',
              fallback: 'Please enter a valid phone number',
            ),
          );
    }
  }

  Future<void> _setPrimaryGoogle(String accountId) async {
    try {
      HapticFeedback.selectionClick();
      await ref
          .read(shellSessionProvider.notifier)
          .setPrimaryGoogleAccount(accountId);
    } catch (_) {
      if (!mounted) return;
      ref
          .read(ertadFeedbackProvider.notifier)
          .showWarning(
            shellTr(
              context,
              'error_retry',
              fallback: 'Something went wrong. Please try again.',
            ),
          );
    }
  }

  Future<void> _removeGoogle(String accountId) async {
    try {
      HapticFeedback.lightImpact();
      await ref
          .read(shellSessionProvider.notifier)
          .removeGoogleAccount(accountId);
    } catch (_) {
      if (!mounted) return;
      ref
          .read(ertadFeedbackProvider.notifier)
          .showWarning(
            shellTr(
              context,
              'error_retry',
              fallback: 'Something went wrong. Please try again.',
            ),
          );
    }
  }

  Future<void> _enterReferralDialog() async {
    final code = await showErtadTextInputDialog(
      context,
      title: shellTr(
        context,
        'ref_enter_code_title',
        fallback: 'Referrer code',
      ),
      hintText: shellTr(
        context,
        'ref_enter_code_hint',
        fallback: 'ERTAD-P-XXXX-XXXX',
      ),
      cancelLabel: shellTr(context, 'cancel', fallback: 'Cancel'),
      confirmLabel: shellTr(context, 'ref_apply_code', fallback: 'Apply'),
      textCapitalization: TextCapitalization.characters,
      uppercaseResult: true,
    );
    if (!mounted || code == null || code.isEmpty) return;
    try {
      String? targetOrgId = ref.read(shellSessionProvider).activeOrgId;
      if (targetOrgId.isEmpty || targetOrgId.startsWith('org-')) {
        final discovered = await ref
            .read(mobileApiClientProvider)
            .fetchDiscoverableOrganizations();
        if (discovered.isEmpty) {
          throw StateError('No discoverable organizations');
        }
        targetOrgId = discovered.first['id']?.toString() ?? '';
      }
      await ref
          .read(shellSessionProvider.notifier)
          .redeemReferralCode(code, organizationId: targetOrgId);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ref
          .read(ertadFeedbackProvider.notifier)
          .showSuccess(
            shellTr(
              context,
              'ref_code_applied',
              fallback: 'Referrer linked successfully',
            ),
          );
    } catch (_) {
      if (!mounted) return;
      ref
          .read(ertadFeedbackProvider.notifier)
          .showWarning(
            shellTr(
              context,
              'ref_code_error',
              fallback: 'Could not apply code.',
            ),
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final session = ref.watch(shellSessionProvider);
    final notifier = ref.read(shellSessionProvider.notifier);
    final isVerified = session.m4AssuranceLevel == 'biometric_verified';
    final displayTitle =
        session.privacyLevel == PrivacyDisclosureLevel.sharedContextOptIn &&
            (session.optInDisplayName?.trim().isNotEmpty ?? false)
        ? session.optInDisplayName!.trim()
        : shellTr(
            context,
            'profile_anonymous_member',
            fallback: 'Anonymous member',
          );

    final prof = session.memberProfile;
    if (_loadedMemberNs != null &&
        _loadedMemberNs != session.memberNamespace) {
      final ns = session.memberNamespace;
      Future<void>.microtask(() => _loadLocalIdentity(memberNs: ns));
    }
    final isKa =
        maybeLocalizationOf(context)?.currentLanguage != AppLanguage.english;
    final serverRegionCode = prof?['regionCode']?.toString().trim() ?? '';
    final effectiveRegionCode = serverRegionCode.isNotEmpty
        ? serverRegionCode
        : _localRegionCode;
    final regionParts = <String>[
      if (effectiveRegionCode != null && effectiveRegionCode.isNotEmpty)
        resolveGeorgianRegionLabel(effectiveRegionCode, georgian: isKa),
      if (session.activeContextLabel.trim().isNotEmpty)
        session.activeContextLabel.trim(),
    ];
    final regionGroupDisplay = regionParts.isNotEmpty
        ? regionParts.join(' · ')
        : shellTr(context, 'profile_val_not_set', fallback: 'Not set');
    final citizenship = prof?['citizenshipCountry']?.toString().trim() ?? '';
    final nfcOk = prof?['sodCscaVerified'] == true || session.m4SodCscaVerified;
    final googleLinked = prof?['googleLinked'] == true;
    final linkedGoogleAccounts =
        (prof?['linkedGoogleAccounts'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(growable: false);
    final hasPhone = prof?['hasPhone'] == true;
    final phoneHint = prof?['phoneHint']?.toString() ?? '';
    final editablePhone =
        hasPhone &&
            _localPhone != null &&
            _matchesPhoneHint(_localPhone!, phoneHint)
        ? _localPhone
        : null;
    final displayedPhone = editablePhone != null
        ? _formatPhoneDisplay(editablePhone)
        : phoneHint;
    final permanentVerification = prof?['permanentVerification'] == true;
    final needsSelfieReauth = isVerified && session.m4NeedsSelfieReauth;

    final refSummary = session.referralSummary;
    final personalCode = refSummary?['personalCode']?.toString() ?? '';
    final invitedBy = refSummary?['invitedBy'] is Map
        ? Map<String, dynamic>.from(refSummary!['invitedBy'] as Map)
        : null;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ErtadModalSheetHeader(
                  icon: isVerified
                      ? Icons.verified_user_rounded
                      : Icons.person_rounded,
                  title: shellTr(
                    context,
                    'profile_sheet_title',
                    fallback: 'My Profile',
                  ),
                  closeTooltip: shellTr(context, 'close', fallback: 'Close'),
                ),
                const SizedBox(height: 12),

                // 1. Clean Identity & Compact Verification Chips Card
                ErtadSurfaceCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ErtadIconCircle(
                            icon: isVerified
                                ? Icons.verified_rounded
                                : Icons.person_rounded,
                            tone: isVerified
                                ? ErtadTone.success
                                : ErtadTone.primary,
                            size: 46,
                            iconSize: 22,
                            radius: 15,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        displayTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                      ),
                                    ),
                                    if (isVerified) ...[
                                      const SizedBox(width: 6),
                                      Icon(
                                        Icons.verified_rounded,
                                        size: 16,
                                        color: p.primary,
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  needsSelfieReauth
                                      ? shellTr(
                                          context,
                                          'm4_reauth_banner_title',
                                          fallback: 'New device detected',
                                        )
                                      : isVerified
                                      ? (permanentVerification
                                            ? shellTr(
                                                context,
                                                'm4_permanent_badge',
                                                fallback:
                                                    'Permanently verified · Never expires',
                                              )
                                            : shellTr(
                                                context,
                                                'profile_verified_status',
                                                fallback: 'Verified',
                                              ))
                                      : shellTr(
                                          context,
                                          'profile_unverified_status',
                                          fallback: 'Unverified',
                                        ),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: needsSelfieReauth
                                            ? p.warning
                                            : isVerified
                                            ? p.success
                                            : p.warning,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _StatusChip(
                            icon: Icons.public_rounded,
                            label: citizenship.isNotEmpty ? citizenship : 'GE',
                            active: citizenship.isNotEmpty,
                          ),
                          _StatusChip(
                            icon: Icons.badge_outlined,
                            label: 'eID',
                            active: nfcOk,
                          ),
                          _StatusChip(
                            icon: Icons.g_mobiledata_rounded,
                            label: 'Google',
                            active: googleLinked,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: needsSelfieReauth
                            ? FilledButton.icon(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  final nav = Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  );
                                  nav.pop();
                                  nav.push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => LivenessScreen(
                                        policy:
                                            VerificationPolicy.defaultFirstParty(),
                                        enrollmentSessionId: 'm4-reauth',
                                        docPortraitBase64: '',
                                        m4Mode: true,
                                        reauthOnly: true,
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.face_retouching_natural_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  shellTr(
                                    context,
                                    'm4_reauth_cta',
                                    fallback: 'Verify with selfie',
                                  ),
                                ),
                              )
                            : isVerified
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: p.success.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: p.success.withValues(alpha: 0.28),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.verified_user_rounded,
                                      size: 18,
                                      color: p.success,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        shellTr(
                                          context,
                                          'm4_device_confirmed_badge',
                                          fallback:
                                              'Permanently verified · This device is confirmed',
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: p.success,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : FilledButton.icon(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  final nav = Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  );
                                  nav.pop();
                                  nav.push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => const IntroScreen(),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.fingerprint_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  shellTr(
                                    context,
                                    'profile_verify_cta',
                                    fallback: 'Verify identity',
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                if (isVerified && prof != null) ...[
                  _ProfileHistoryCard(
                    profile: prof,
                    installationId: _installationId,
                  ),
                  const SizedBox(height: 12),
                ],

                // 2. Personal Details (on-device encrypted eID + server region/group)
                ErtadSurfaceCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_localFullName != null) ...[
                        _ProfileInfoRow(
                          icon: Icons.badge_outlined,
                          label: shellTr(
                            context,
                            'profile_full_name',
                            fallback: 'Full name',
                          ),
                          value: _localFullName!,
                        ),
                        Divider(height: 16, color: p.hairline),
                      ],
                      if (_localBirthDate != null) ...[
                        _ProfileInfoRow(
                          icon: Icons.cake_outlined,
                          label: shellTr(
                            context,
                            'profile_birth_date',
                            fallback: 'Date of birth',
                          ),
                          value: _localBirthDate!,
                        ),
                        Divider(height: 16, color: p.hairline),
                      ],
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _pickRegion(effectiveRegionCode),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: _ProfileInfoRow(
                                  icon: Icons.location_on_outlined,
                                  label: shellTr(
                                    context,
                                    'profile_region_group',
                                    fallback: 'Region / Group',
                                  ),
                                  value: regionGroupDisplay,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.edit_outlined,
                                size: 15,
                                color: p.muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_localFullName != null ||
                          _localBirthDate != null) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(
                              Icons.lock_outline_rounded,
                              size: 13,
                              color: p.muted,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                shellTr(
                                  context,
                                  'profile_device_only_hint',
                                  fallback: 'Stored on this device only',
                                ),
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: p.muted),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // 3. Phone Number & Personal Referral Card (clear action button)
                ErtadSurfaceCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      ListTile(
                        minTileHeight: 60,
                        leading: Icon(Icons.phone_outlined, color: p.primary),
                        title: Text(
                          hasPhone && displayedPhone.isNotEmpty
                              ? displayedPhone
                              : shellTr(
                                  context,
                                  'profile_phone_title',
                                  fallback: 'Phone Number',
                                ),
                          style: hasPhone && displayedPhone.isNotEmpty
                              ? Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontFamily: 'monospace')
                              : null,
                        ),
                        subtitle: hasPhone
                            ? null
                            : Text(
                                shellTr(
                                  context,
                                  'profile_val_not_set',
                                  fallback: 'Not set',
                                ),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                        trailing: FilledButton.tonal(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            _editPhoneDialog(
                              hasPhone: hasPhone,
                              initialPhone: editablePhone,
                              phoneHint: phoneHint,
                            );
                          },
                          child: Text(
                            hasPhone
                                ? shellTr(
                                    context,
                                    'profile_edit_phone',
                                    fallback: 'Edit',
                                  )
                                : '+ ${shellTr(context, 'profile_add_phone', fallback: 'Add')}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _editPhoneDialog(
                            hasPhone: hasPhone,
                            initialPhone: editablePhone,
                            phoneHint: phoneHint,
                          );
                        },
                      ),
                      if (personalCode.isNotEmpty || session.isLiveConnected) ...[
                        if (personalCode.isNotEmpty) ...[
                          Divider(height: 1, color: p.hairline),
                          ListTile(
                            minTileHeight: 56,
                            leading: Icon(
                              Icons.qr_code_2_rounded,
                              color: p.primary,
                            ),
                            title: Text(
                              personalCode,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    color: p.primary,
                                  ),
                            ),
                            subtitle: Text(
                              shellTr(
                                context,
                                'profile_referral_title',
                                fallback: 'My personal referral code',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: shellTr(
                                    context,
                                    'copy',
                                    fallback: 'Copy',
                                  ),
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    Clipboard.setData(
                                      ClipboardData(text: personalCode),
                                    );
                                    ref
                                        .read(ertadFeedbackProvider.notifier)
                                        .showSuccess(
                                          shellTr(
                                            context,
                                            'profile_code_copied',
                                            fallback: 'Code copied',
                                          ),
                                        );
                                  },
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                ),
                                IconButton(
                                  tooltip: shellTr(
                                    context,
                                    'profile_share_invite',
                                    fallback: 'Share',
                                  ),
                                  onPressed: () {
                                    HapticFeedback.selectionClick();
                                    SharePlus.instance.share(
                                      ShareParams(text: 'ERTAD · $personalCode'),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.share_rounded,
                                    size: 18,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        Divider(height: 1, color: p.hairline),
                        ListTile(
                          minTileHeight: 50,
                          leading: Icon(
                            Icons.account_tree_outlined,
                            color: p.muted,
                          ),
                          title: Text(
                            invitedBy != null
                                ? '${shellTr(context, 'ref_invited_by', fallback: 'Invited by')}: ${invitedBy['displayLabel'] ?? invitedBy['code'] ?? ''}'
                                : shellTr(
                                    context,
                                    'ref_enter_code_title',
                                    fallback: 'Have a referrer code?',
                                  ),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          trailing: invitedBy == null && session.isLiveConnected
                              ? Icon(
                                  Icons.add_rounded,
                                  size: 20,
                                  color: p.primary,
                                )
                              : null,
                          onTap: invitedBy == null && session.isLiveConnected
                              ? () {
                                  HapticFeedback.selectionClick();
                                  _enterReferralDialog();
                                }
                              : null,
                        ),
                      ],
                    ],
                  ),
                ),

                if (linkedGoogleAccounts.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ErtadSurfaceCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.g_mobiledata_rounded,
                              size: 20,
                              color: p.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                shellTr(
                                  context,
                                  'profile_google_accounts',
                                  fallback: 'Linked Google accounts',
                                ),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ...linkedGoogleAccounts.map((acc) {
                          final accId = acc['id']?.toString() ?? '';
                          final emailHint = acc['emailHint']?.toString() ?? '';
                          final isPrimary = acc['isPrimary'] == true;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Icon(
                                  isPrimary
                                      ? Icons.star_rounded
                                      : Icons.alternate_email_rounded,
                                  size: 16,
                                  color: isPrimary ? p.primary : p.muted,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    emailHint.isNotEmpty ? emailHint : 'Google',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ),
                                if (isPrimary)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: p.primarySoft,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      shellTr(
                                        context,
                                        'profile_google_primary',
                                        fallback: 'Primary',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: p.primary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  )
                                else if (accId.isNotEmpty)
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      minimumSize: const Size(0, 30),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: () => _setPrimaryGoogle(accId),
                                    child: Text(
                                      shellTr(
                                        context,
                                        'profile_google_make_primary',
                                        fallback: 'Make primary',
                                      ),
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                if (linkedGoogleAccounts.length > 1 &&
                                    accId.isNotEmpty)
                                  IconButton(
                                    tooltip: shellTr(
                                      context,
                                      'delete',
                                      fallback: 'Remove',
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                      color: p.muted,
                                    ),
                                    onPressed: () => _removeGoogle(accId),
                                  ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],

                // 3. Authorized local group workspace switcher & admission finder
                if (session.isLiveConnected) ...[
                  const SizedBox(height: 14),
                  Text(
                    shellTr(
                      context,
                      'territory_local_groups',
                      fallback: 'My local groups',
                    ),
                    style: Theme.of(
                      context,
                    ).textTheme.labelMedium?.copyWith(color: p.muted),
                  ),
                  const SizedBox(height: 8),
                  ...session.activeOrgGroups.map((grp) {
                    final selected = grp.unitId == session.activeGroup?.unitId;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ErtadSurfaceCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        backgroundColor: selected ? p.primarySoft : p.surface,
                        borderColor: selected ? p.primary : p.hairline,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          notifier.selectGroup(grp.unitId);
                          Navigator.of(context).pop();
                        },
                        child: Row(
                          children: [
                            Icon(
                              selected
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded,
                              color: selected ? p.primary : p.muted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    grp.unitName,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                  ),
                                  Text(
                                    grp.positionName,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(color: p.muted),
                                  ),
                                ],
                              ),
                            ),
                            if (grp.isPrimary)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: p.primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  shellTr(
                                    context,
                                    'territory_primary_badge',
                                    fallback: 'Primary',
                                  ),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: p.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              )
                            else
                              IconButton(
                                tooltip: shellTr(
                                  context,
                                  'territory_set_primary',
                                  fallback: 'Set as primary',
                                ),
                                icon: Icon(
                                  Icons.star_outline_rounded,
                                  size: 20,
                                  color: p.muted,
                                ),
                                onPressed: () async {
                                  HapticFeedback.selectionClick();
                                  try {
                                    await notifier.setPrimaryGroup(
                                      grp.membershipId,
                                    );
                                    if (!context.mounted) return;
                                    ref
                                        .read(ertadFeedbackProvider.notifier)
                                        .showSuccess(
                                          shellTr(
                                            context,
                                            'territory_primary_updated',
                                            fallback:
                                                'Primary local group updated',
                                          ),
                                        );
                                  } catch (_) {
                                    if (!context.mounted) return;
                                    ref
                                        .read(ertadFeedbackProvider.notifier)
                                        .showWarning(
                                          shellTr(
                                            context,
                                            'error_retry',
                                            fallback:
                                                'Could not update primary group',
                                          ),
                                        );
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
                    );
                  }),
                  ...session.pendingAdmissions.map((req) {
                    final uName = req['unitName']?.toString() ?? '';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ErtadSurfaceCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        borderColor: p.warning.withValues(alpha: 0.5),
                        child: Row(
                          children: [
                            Icon(
                              Icons.hourglass_top_rounded,
                              color: p.warning,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                uName,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                            Text(
                              shellTr(
                                context,
                                'territory_pending_badge',
                                fallback: 'Pending review',
                              ),
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: p.warning),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        showTerritoryAdmissionSheet(context);
                      },
                      icon: const Icon(
                        Icons.add_location_alt_outlined,
                        size: 18,
                      ),
                      label: Text(
                        shellTr(
                          context,
                          'territory_find_group',
                          fallback: 'Browse & join local group',
                        ),
                      ),
                    ),
                  ),
                ],

                // 4. Only show organization switcher if member belongs to >1 organizations
                if (session.organizations.length > 1) ...[
                  const SizedBox(height: 14),
                  Text(
                    shellTr(
                      context,
                      'profile_groups_section',
                      fallback: 'Organization & Group',
                    ),
                    style: Theme.of(
                      context,
                    ).textTheme.labelMedium?.copyWith(color: p.muted),
                  ),
                  const SizedBox(height: 8),
                  ...session.organizations.map((org) {
                    final selected = org.id == session.activeOrgId;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ErtadSurfaceCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        backgroundColor: selected ? p.primarySoft : p.surface,
                        borderColor: selected ? p.primary : p.hairline,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          notifier.selectOrganization(org.id);
                          Navigator.of(context).pop();
                        },
                        child: Row(
                          children: [
                            Icon(
                              selected
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded,
                              color: selected ? p.primary : p.muted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                [org.name, org.unitName]
                                    .map((s) => s.trim())
                                    .where((s) => s.isNotEmpty)
                                    .join(' · '),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;

  const _StatusChip({
    required this.icon,
    required this.label,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final fg = active ? p.success : p.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: active ? p.success.withValues(alpha: 0.12) : p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: active ? p.success.withValues(alpha: 0.35) : p.hairline,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(active ? Icons.check_circle_rounded : icon, size: 15, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileInfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _ProfileInfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Row(
      children: [
        Icon(icon, size: 18, color: p.primary),
        const SizedBox(width: 10),
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: p.muted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _ProfileHistoryCard extends StatelessWidget {
  final Map<String, dynamic> profile;
  final String? installationId;

  const _ProfileHistoryCard({required this.profile, this.installationId});

  String _shortDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    return iso.length >= 10 ? iso.substring(0, 10) : iso;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final stats = profile['identityStats'] is Map
        ? Map<String, dynamic>.from(profile['identityStats'] as Map)
        : const <String, dynamic>{};
    final devices = (profile['devices'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList(growable: false);
    final history = (profile['verificationHistory'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList(growable: false);
    final docsCount = (profile['documentsCount'] as num?)?.toInt() ?? 0;

    if (stats.isEmpty && devices.isEmpty && history.isEmpty && docsCount == 0) {
      return const SizedBox.shrink();
    }

    return ErtadSurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: p.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  shellTr(
                    context,
                    'profile_history_section',
                    fallback: 'Verification & activity history',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (profile['permanentVerification'] == true)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: p.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    shellTr(
                      context,
                      'profile_never_expires',
                      fallback: 'Permanent',
                    ),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: p.success,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (stats.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _StatBadge(
                  label: shellTr(
                    context,
                    'profile_stats_points',
                    fallback: 'Points',
                  ),
                  value: '${stats['pointsBalance'] ?? 0}',
                ),
                _StatBadge(
                  label: shellTr(
                    context,
                    'profile_stats_tasks',
                    fallback: 'Tasks done',
                  ),
                  value: '${stats['tasksCompleted'] ?? 0}',
                ),
                _StatBadge(
                  label: shellTr(
                    context,
                    'profile_stats_votes',
                    fallback: 'Votes cast',
                  ),
                  value: '${stats['votesCast'] ?? 0}',
                ),
                _StatBadge(
                  label: shellTr(
                    context,
                    'profile_stats_referrals',
                    fallback: 'Referrals',
                  ),
                  value: '${stats['referralsCount'] ?? 0}',
                ),
                if (docsCount > 0)
                  _StatBadge(
                    label: shellTr(
                      context,
                      'profile_docs_count_label',
                      fallback: 'Documents',
                    ),
                    value: '$docsCount',
                  ),
              ],
            ),
          ],
          if (devices.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              shellTr(
                context,
                'profile_devices_label',
                fallback: 'Trusted devices',
              ),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: p.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Builder(
              builder: (context) {
                final currentId = installationId;
                return Column(
                  children: devices
                      .take(5)
                      .map((dev) {
                        final devId = dev['deviceId']?.toString() ?? '';
                        final shortId = devId.length > 8
                            ? devId.substring(0, 8)
                            : devId;
                        final platform =
                            (dev['platform']?.toString() ?? 'android')
                                .toUpperCase();
                        final isCurrent =
                            currentId != null && devId == currentId;
                        final dateLabel = _shortDate(
                          dev['lastSeenAt']?.toString(),
                        );
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: [
                              Icon(
                                platform == 'IOS'
                                    ? Icons.phone_iphone_rounded
                                    : Icons.phone_android_rounded,
                                size: 16,
                                color: isCurrent ? p.success : p.muted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '$platform · $shortId${dateLabel.isNotEmpty ? ' ($dateLabel)' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              if (isCurrent)
                                Text(
                                  shellTr(
                                    context,
                                    'profile_current_device',
                                    fallback: 'Current',
                                  ),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: p.success,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                            ],
                          ),
                        );
                      })
                      .toList(growable: false),
                );
              },
            ),
          ],
          if (history.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              shellTr(
                context,
                'profile_verifications_label',
                fallback: 'Verification log',
              ),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: p.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            ...history.take(5).map((item) {
              final kind = item['sessionKind']?.toString() ?? 'enrollment';
              final ok = item['passed'] == true;
              final title = kind == 'reauth'
                  ? shellTr(
                      context,
                      'profile_event_reauth',
                      fallback: 'Selfie device confirmation',
                    )
                  : shellTr(
                      context,
                      'profile_event_enrollment',
                      fallback: 'Initial eID verification',
                    );
              final rawMatch = item['faceMatchScore'];
              final matchPct = rawMatch is num
                  ? (rawMatch * 100).round()
                  : null;
              final label = matchPct != null
                  ? '$title · ${shellTr(context, 'profile_match_prefix', fallback: 'Match')} $matchPct%'
                  : title;
              final when = _shortDate(item['createdAt']?.toString());
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(
                      ok
                          ? Icons.check_circle_outline_rounded
                          : Icons.error_outline_rounded,
                      size: 15,
                      color: ok ? p.success : p.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    if (when.isNotEmpty)
                      Text(
                        when,
                        style: Theme.of(
                          context,
                        ).textTheme.labelSmall?.copyWith(color: p.muted),
                      ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

class _StatBadge extends StatelessWidget {
  final String label;
  final String value;

  const _StatBadge({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: p.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }
}

class _CountryPhoneSheet extends StatefulWidget {
  final bool hasPhone;
  final String? initialPhone;
  final String phoneHint;

  const _CountryPhoneSheet({
    required this.hasPhone,
    this.initialPhone,
    this.phoneHint = '',
  });

  @override
  State<_CountryPhoneSheet> createState() => _CountryPhoneSheetState();
}

class _CountryPhoneSheetState extends State<_CountryPhoneSheet> {
  static const List<({String code, String label})> _codes = [
    (code: '+995', label: '🇬🇪 +995 (GE)'),
    (code: '+1', label: '🇺🇸 +1 (US/CA)'),
    (code: '+44', label: '🇬🇧 +44 (UK)'),
    (code: '+49', label: '🇩🇪 +49 (DE)'),
    (code: '+33', label: '🇫🇷 +33 (FR)'),
    (code: '+39', label: '🇮🇹 +39 (IT)'),
    (code: '+34', label: '🇪🇸 +34 (ES)'),
    (code: '+30', label: '🇬🇷 +30 (GR)'),
    (code: '+48', label: '🇵🇱 +48 (PL)'),
    (code: '+90', label: '🇹🇷 +90 (TR)'),
    (code: '+374', label: '🇦🇲 +374 (AM)'),
    (code: '+994', label: '🇦🇿 +994 (AZ)'),
    (code: '+380', label: '🇺🇦 +380 (UA)'),
    (code: '+972', label: '🇮🇱 +972 (IL)'),
    (code: '+31', label: '🇳🇱 +31 (NL)'),
    (code: '+32', label: '🇧🇪 +32 (BE)'),
    (code: '+41', label: '🇨🇭 +41 (CH)'),
    (code: '+43', label: '🇦🇹 +43 (AT)'),
    (code: '+46', label: '🇸🇪 +46 (SE)'),
    (code: '+420', label: '🇨🇿 +420 (CZ)'),
  ];

  String _selectedCode = '+995';
  String? _validationError;
  final TextEditingController _customCodeCtrl = TextEditingController();
  final TextEditingController _numberCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    final raw = (widget.initialPhone ?? '').trim();
    if (raw.isEmpty) return;
    final clean = raw.replaceAll(RegExp(r'[^0-9+]'), '');
    final sortedCodes = _codes.toList()
      ..sort((a, b) => b.code.length.compareTo(a.code.length));
    String? matched;
    for (final entry in sortedCodes) {
      if (clean.startsWith(entry.code)) {
        matched = entry.code;
        break;
      }
    }
    if (matched != null) {
      _selectedCode = matched;
      _numberCtrl.text = clean.substring(matched.length);
    } else if (clean.startsWith('+') && clean.length > 5) {
      _selectedCode = 'OTHER';
      final digits = clean.substring(1);
      final ccLen = digits.length >= 10 ? digits.length - 9 : 3;
      _customCodeCtrl.text = digits.substring(0, ccLen);
      _numberCtrl.text = digits.substring(ccLen);
    } else {
      _numberCtrl.text = clean.replaceAll('+', '');
    }
  }

  @override
  void dispose() {
    _customCodeCtrl.dispose();
    _numberCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final codeDigits = _selectedCode == 'OTHER'
        ? _customCodeCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')
        : _selectedCode.replaceAll(RegExp(r'[^0-9]'), '');
    var localDigits = _numberCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (codeDigits.isNotEmpty &&
        localDigits.startsWith(codeDigits) &&
        localDigits.length >= codeDigits.length + 7) {
      localDigits = localDigits.substring(codeDigits.length);
    }
    if (codeDigits.isEmpty || localDigits.length < 5) {
      setState(() {
        _validationError = shellTr(
          context,
          'profile_phone_min_digits',
          fallback: 'Enter at least 5 digits',
        );
      });
      return;
    }
    Navigator.of(context).pop('+$codeDigits$localDigits');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ErtadModalSheetHeader(
              icon: Icons.phone_outlined,
              title: shellTr(
                context,
                'profile_phone_title',
                fallback: 'Phone Number',
              ),
              closeTooltip: shellTr(context, 'close', fallback: 'Close'),
            ),
            if (widget.initialPhone == null && widget.phoneHint.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '${shellTr(context, 'current_label', fallback: 'Current')}: ${widget.phoneHint}',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: p.muted),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 4,
                  child: ErtadSelectField<String>(
                    label: shellTr(
                      context,
                      'profile_phone_country_label',
                      fallback: 'Country code',
                    ),
                    value: _selectedCode,
                    sheetIcon: Icons.public_rounded,
                    searchHint: shellTr(
                      context,
                      'search',
                      fallback: 'Search',
                    ),
                    options: [
                      ..._codes.map(
                        (c) => ErtadSelectOption<String>(
                          value: c.code,
                          label: c.label,
                        ),
                      ),
                      ErtadSelectOption<String>(
                        value: 'OTHER',
                        label: shellTr(
                          context,
                          'profile_phone_custom_code',
                          fallback: 'Custom +',
                        ),
                        icon: Icons.edit_outlined,
                      ),
                    ],
                    onChanged: (v) => setState(() {
                      _selectedCode = v;
                      _validationError = null;
                    }),
                  ),
                ),
                if (_selectedCode == 'OTHER') ...[
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 82,
                    child: TextField(
                      controller: _customCodeCtrl,
                      keyboardType: TextInputType.phone,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(5),
                      ],
                      onChanged: (_) {
                        if (_validationError != null) {
                          setState(() => _validationError = null);
                        }
                      },
                      decoration: const InputDecoration(
                        prefixText: '+',
                        hintText: '995',
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Expanded(
                  flex: 5,
                  child: TextField(
                    controller: _numberCtrl,
                    autofocus: true,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9\s\-()]')),
                    ],
                    onChanged: (_) {
                      if (_validationError != null) {
                        setState(() => _validationError = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: shellTr(
                        context,
                        'profile_phone_number_label',
                        fallback: 'Number',
                      ),
                      hintText: '5XX XX XX XX',
                      errorText: _validationError,
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (widget.hasPhone)
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: p.danger),
                    onPressed: () => Navigator.of(context).pop('__CLEAR__'),
                    child: Text(shellTr(context, 'delete', fallback: 'Remove')),
                  ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(shellTr(context, 'cancel', fallback: 'Cancel')),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _submit,
                  child: Text(shellTr(context, 'save', fallback: 'Save')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
