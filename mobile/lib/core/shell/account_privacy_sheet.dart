import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../screens/auth/sign_in_screen.dart';
import '../../screens/settings/help_screen.dart';
import '../../services/localization_service.dart';
import '../../services/storage_service.dart';
import '../feedback/ertad_feedback.dart';
import '../network/mobile_api_client.dart';
import '../state/shell_providers.dart';
import '../theme/ertad_theme.dart';
import '../widgets/ertad_ui.dart';
import 'shell_l10n.dart';

/// Opens the clean, compact Settings & Privacy sheet.
Future<void> showAccountPrivacySheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const AccountPrivacySheet(),
  );
}

class AccountPrivacySheet extends ConsumerWidget {
  const AccountPrivacySheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.ertad;
    final themeMode = ref.watch(themeModeProvider);
    final session = ref.watch(shellSessionProvider);
    final loc = maybeLocalizationOf(context);
    final currentLang = loc?.currentLanguage ?? AppLanguage.english;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                  child: ErtadModalSheetHeader(
                    icon: Icons.tune_rounded,
                    title: shellTr(
                      context,
                      'account_privacy_title',
                      fallback: 'Account & Privacy',
                    ),
                    closeTooltip: shellTr(context, 'close', fallback: 'Close'),
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 28 + bottomInset),
                    children: [
                      // 1. Compact Visibility Toggle (Anonymous | Public)
                      Text(
                        shellTr(
                          context,
                          'privacy_title',
                          fallback: 'Profile visibility',
                        ),
                        style: Theme.of(
                          context,
                        ).textTheme.labelLarge?.copyWith(color: p.muted),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<PrivacyDisclosureLevel>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment<PrivacyDisclosureLevel>(
                            value: PrivacyDisclosureLevel.privateHidden,
                            icon: const Icon(
                              Icons.visibility_off_outlined,
                              size: 17,
                            ),
                            label: Text(
                              shellTr(
                                context,
                                'privacy_private',
                                fallback: 'Anonymous',
                              ),
                            ),
                          ),
                          ButtonSegment<PrivacyDisclosureLevel>(
                            value: PrivacyDisclosureLevel.sharedContextOptIn,
                            icon: const Icon(Icons.badge_outlined, size: 17),
                            label: Text(
                              shellTr(
                                context,
                                'privacy_optin',
                                fallback: 'Public',
                              ),
                            ),
                          ),
                        ],
                        selected: <PrivacyDisclosureLevel>{
                          session.privacyLevel,
                        },
                        onSelectionChanged: (sel) async {
                          if (sel.isEmpty ||
                              sel.first == session.privacyLevel) {
                            return;
                          }
                          final target = sel.first;
                          HapticFeedback.selectionClick();
                          final confirmed = await showErtadConfirmSheet(
                            context,
                            icon: Icons.visibility_outlined,
                            title: shellTr(
                              context,
                              'privacy_confirm_title',
                              fallback: 'Change privacy mode',
                            ),
                            body: target ==
                                    PrivacyDisclosureLevel.sharedContextOptIn
                                ? shellTr(
                                    context,
                                    'privacy_confirm_public',
                                    fallback:
                                        'Your name will be visible in groups and chats. Switch to public?',
                                  )
                                : shellTr(
                                    context,
                                    'privacy_confirm_private',
                                    fallback:
                                        'Only an anonymous code will be shown in groups and chats. Switch to anonymous?',
                                  ),
                            cancelLabel: shellTr(
                              context,
                              'cancel',
                              fallback: 'Cancel',
                            ),
                            confirmLabel: shellTr(
                              context,
                              'confirm',
                              fallback: 'Confirm',
                            ),
                          );
                          if (confirmed == true) {
                            HapticFeedback.lightImpact();
                            try {
                              await ref
                                  .read(shellSessionProvider.notifier)
                                  .setPrivacyLevel(target);
                            } catch (err) {
                              if (context.mounted) {
                                ref
                                    .read(ertadFeedbackProvider.notifier)
                                    .showError(err);
                              }
                            }
                          }
                        },
                      ),
                      const SizedBox(height: 6),
                      Text(
                        session.privacyLevel ==
                                PrivacyDisclosureLevel.privateHidden
                            ? shellTr(
                                context,
                                'privacy_private_desc',
                                fallback:
                                    'Only an anonymous code is shown in groups.',
                              )
                            : shellTr(
                                context,
                                'privacy_optin_desc',
                                fallback:
                                    'Your chosen name is visible in groups and chats.',
                              ),
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: p.muted),
                      ),
                      if (session.privacyLevel ==
                          PrivacyDisclosureLevel.sharedContextOptIn) ...[
                        const SizedBox(height: 10),
                        ErtadSurfaceCard(
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            minTileHeight: 52,
                            leading: Icon(
                              Icons.badge_outlined,
                              color: p.primary,
                            ),
                            title: Text(
                              (session.optInDisplayName?.trim().isNotEmpty ??
                                      false)
                                  ? session.optInDisplayName!.trim()
                                  : shellTr(
                                      context,
                                      'profile_val_not_set',
                                      fallback: 'Not set',
                                    ),
                            ),
                            subtitle: Text(
                              shellTr(
                                context,
                                'privacy_public_name',
                                fallback: 'Public display name',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            trailing: Icon(
                              Icons.edit_outlined,
                              size: 18,
                              color: p.muted,
                            ),
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              final edited = await showErtadTextInputDialog(
                                context,
                                title: shellTr(
                                  context,
                                  'privacy_public_name',
                                  fallback: 'Public display name',
                                ),
                                hintText: shellTr(
                                  context,
                                  'privacy_public_name_hint',
                                  fallback: 'Name visible in groups and chats',
                                ),
                                initialValue: session.optInDisplayName?.trim(),
                                cancelLabel: shellTr(
                                  context,
                                  'cancel',
                                  fallback: 'Cancel',
                                ),
                                confirmLabel: shellTr(
                                  context,
                                  'save',
                                  fallback: 'Save',
                                ),
                              );
                              if (edited == null ||
                                  edited.isEmpty ||
                                  !context.mounted) {
                                return;
                              }
                              try {
                                await ref
                                    .read(shellSessionProvider.notifier)
                                    .setPrivacyLevel(
                                      PrivacyDisclosureLevel
                                          .sharedContextOptIn,
                                      displayName: edited,
                                    );
                                if (context.mounted) {
                                  ref
                                      .read(ertadFeedbackProvider.notifier)
                                      .showSuccess(
                                        shellTr(
                                          context,
                                          'privacy_public_name_saved',
                                          fallback: 'Public display name saved',
                                        ),
                                      );
                                }
                              } catch (err) {
                                if (context.mounted) {
                                  ref
                                      .read(ertadFeedbackProvider.notifier)
                                      .showError(err);
                                }
                              }
                            },
                          ),
                        ),
                      ],

                      const SizedBox(height: 18),

                      // 2. Opt-in Parallel Notification Channels (Push / Telegram / WhatsApp / Viber)
                      _NotificationChannelsSection(
                        channels: session.notificationChannels,
                        isLiveConnected: session.isLiveConnected,
                        memberNamespace: session.memberNamespace,
                        onToggle: (channel, enabled, handle) async {
                          HapticFeedback.selectionClick();
                          try {
                            await ref
                                .read(shellSessionProvider.notifier)
                                .updateNotificationChannel(
                                  channel: channel,
                                  enabled: enabled,
                                  handle: handle,
                                );
                          } catch (err) {
                            if (context.mounted) {
                              ref
                                  .read(ertadFeedbackProvider.notifier)
                                  .showError(err);
                            }
                          }
                        },
                      ),

                      const SizedBox(height: 18),

                      // 2b. Anti-Fatigue Feed Notification Preferences & Quiet Hours
                      _FeedNotificationsSection(
                        isLiveConnected: session.isLiveConnected,
                      ),

                      const SizedBox(height: 18),

                      // 3. Appearance & Language (icons-only theme + flags-only language)
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: SegmentedButton<ThemeMode>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment<ThemeMode>(
                                  value: ThemeMode.light,
                                  tooltip: shellTr(
                                    context,
                                    'theme_light',
                                    fallback: 'Light',
                                  ),
                                  icon: const Icon(
                                    Icons.light_mode_rounded,
                                    size: 20,
                                  ),
                                ),
                                ButtonSegment<ThemeMode>(
                                  value: ThemeMode.system,
                                  tooltip: shellTr(
                                    context,
                                    'theme_system',
                                    fallback: 'System',
                                  ),
                                  icon: const Icon(
                                    Icons.brightness_auto_rounded,
                                    size: 20,
                                  ),
                                ),
                                ButtonSegment<ThemeMode>(
                                  value: ThemeMode.dark,
                                  tooltip: shellTr(
                                    context,
                                    'theme_dark',
                                    fallback: 'Dark',
                                  ),
                                  icon: const Icon(
                                    Icons.dark_mode_rounded,
                                    size: 20,
                                  ),
                                ),
                              ],
                              selected: <ThemeMode>{themeMode},
                              onSelectionChanged: (modes) {
                                if (modes.isNotEmpty) {
                                  HapticFeedback.selectionClick();
                                  ref
                                      .read(themeModeProvider.notifier)
                                      .setThemeMode(modes.first);
                                }
                              },
                            ),
                          ),
                          if (loc != null) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: SegmentedButton<AppLanguage>(
                                showSelectedIcon: false,
                                segments: const [
                                  ButtonSegment<AppLanguage>(
                                    value: AppLanguage.georgian,
                                    tooltip: 'ქართული',
                                    label: Text(
                                      '🇬🇪',
                                      style: TextStyle(fontSize: 18),
                                    ),
                                  ),
                                  ButtonSegment<AppLanguage>(
                                    value: AppLanguage.english,
                                    tooltip: 'English',
                                    label: Text(
                                      '🇬🇧',
                                      style: TextStyle(fontSize: 18),
                                    ),
                                  ),
                                ],
                                selected: <AppLanguage>{currentLang},
                                onSelectionChanged: (langs) {
                                  if (langs.isNotEmpty) {
                                    HapticFeedback.selectionClick();
                                    loc.setLanguage(langs.first);
                                  }
                                },
                              ),
                            ),
                          ],
                        ],
                      ),

                      const SizedBox(height: 16),

                      // 4. Help
                      ErtadSurfaceCard(
                        padding: EdgeInsets.zero,
                        child: ListTile(
                          minTileHeight: 52,
                          leading: Icon(
                            Icons.help_outline_rounded,
                            color: p.primary,
                          ),
                          title: Text(
                            shellTr(context, 'help_support', fallback: 'Help'),
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: p.muted,
                          ),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            final nav = Navigator.of(
                              context,
                              rootNavigator: true,
                            );
                            nav.pop();
                            nav.push(
                              MaterialPageRoute<void>(
                                builder: (_) => const HelpScreen(),
                              ),
                            );
                          },
                        ),
                      ),

                      if (!kReleaseMode) ...[
                        const SizedBox(height: 16),
                        Text(
                          shellTr(
                            context,
                            'dev_persona_title',
                            fallback: 'Dev Workspace Persona',
                          ),
                          style: Theme.of(
                            context,
                          ).textTheme.labelSmall?.copyWith(color: p.muted),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<DevPersona>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment<DevPersona>(
                              value: DevPersona.member,
                              label: Text(
                                shellTr(
                                  context,
                                  'dev_persona_member',
                                  fallback: 'Member',
                                ),
                              ),
                            ),
                            ButtonSegment<DevPersona>(
                              value: DevPersona.groupManager,
                              label: Text(
                                shellTr(
                                  context,
                                  'dev_persona_manager',
                                  fallback: 'Group Manager',
                                ),
                              ),
                            ),
                          ],
                          selected: <DevPersona>{session.devPersona},
                          onSelectionChanged: (personas) {
                            if (personas.isNotEmpty) {
                              HapticFeedback.selectionClick();
                              ref
                                  .read(shellSessionProvider.notifier)
                                  .setDevPersona(personas.first);
                            }
                          },
                        ),
                      ],

                      const SizedBox(height: 20),

                      // 5. Sign Out (always at the very bottom, unmistakable logout style)
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: p.danger,
                            side: BorderSide(
                              color: p.danger.withValues(alpha: 0.45),
                            ),
                            minimumSize: const Size(double.infinity, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () async {
                            HapticFeedback.selectionClick();
                            final confirmed = await showErtadConfirmSheet(
                              context,
                              icon: Icons.logout_rounded,
                              destructive: true,
                              title: shellTr(
                                context,
                                'logout_confirm_title',
                                fallback: 'Sign out',
                              ),
                              body: shellTr(
                                context,
                                'logout_confirm_body',
                                fallback: 'Are you sure you want to sign out?',
                              ),
                              cancelLabel: shellTr(
                                context,
                                'cancel',
                                fallback: 'Cancel',
                              ),
                              confirmLabel: shellTr(
                                context,
                                'logout_button',
                                fallback: 'Sign out',
                              ),
                            );
                            if (confirmed == true && context.mounted) {
                              HapticFeedback.mediumImpact();
                              final nav = Navigator.of(
                                context,
                                rootNavigator: true,
                              );
                              final hostContext = nav.context;
                              final router = GoRouter.maybeOf(hostContext);
                              await ref
                                  .read(shellSessionProvider.notifier)
                                  .signOut();
                              if (!context.mounted) return;
                              if (nav.canPop()) {
                                nav.pop();
                              }
                              if (router != null) {
                                router.go('/sign-in');
                              } else {
                                nav.pushAndRemoveUntil(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const SignInScreen(),
                                  ),
                                  (_) => false,
                                );
                              }
                            }
                          },
                          icon: const Icon(Icons.logout_rounded, size: 19),
                          label: Text(
                            shellTr(
                              context,
                              'logout_button',
                              fallback: 'Sign out',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _NotificationChannelsSection extends StatelessWidget {
  final List<Map<String, dynamic>> channels;
  final bool isLiveConnected;
  final String memberNamespace;
  final Future<void> Function(String channel, bool enabled, String? handle)
  onToggle;

  const _NotificationChannelsSection({
    required this.channels,
    required this.isLiveConnected,
    required this.memberNamespace,
    required this.onToggle,
  });

  static const _defaults = <Map<String, dynamic>>[
    {
      'channel': 'push',
      'platformEnabled': false,
      'enabled': false,
      'handleHint': '',
    },
    {
      'channel': 'telegram',
      'platformEnabled': false,
      'enabled': false,
      'handleHint': '',
    },
    {
      'channel': 'whatsapp',
      'platformEnabled': false,
      'enabled': false,
      'handleHint': '',
    },
    {
      'channel': 'viber',
      'platformEnabled': false,
      'enabled': false,
      'handleHint': '',
    },
  ];

  Future<String?> _promptHandle(
    BuildContext context,
    String channelKey,
    String label,
  ) async {
    String? savedHandle;
    try {
      savedHandle = await StorageService().getNotificationHandle(
        memberNamespace,
        channelKey,
      );
    } catch (_) {}
    if (!context.mounted) return null;
    return showErtadTextInputDialog(
      context,
      title:
          '$label · ${shellTr(context, 'notif_ch_enter_handle', fallback: 'Enter contact')}',
      hintText: shellTr(
        context,
        'notif_ch_handle_hint',
        fallback: '@username or +995...',
      ),
      initialValue: savedHandle,
      cancelLabel: shellTr(context, 'cancel', fallback: 'Cancel'),
      confirmLabel: shellTr(context, 'save', fallback: 'Save'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final items = channels.isNotEmpty ? channels : _defaults;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          shellTr(
            context,
            'notif_channels_title',
            fallback: 'Notification channels',
          ),
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: p.muted),
        ),
        const SizedBox(height: 8),
        ErtadSurfaceCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: items
                .map((ch) {
                  final key = ch['channel']?.toString() ?? 'push';
                  final enabled = ch['enabled'] == true;
                  final platformEnabled = ch['platformEnabled'] == true;
                  final hint = ch['handleHint']?.toString() ?? '';
                  final (IconData icon, String label) = switch (key) {
                    'telegram' => (
                      Icons.send_rounded,
                      shellTr(
                        context,
                        'notif_ch_telegram',
                        fallback: 'Telegram',
                      ),
                    ),
                    'whatsapp' => (
                      Icons.chat_rounded,
                      shellTr(
                        context,
                        'notif_ch_whatsapp',
                        fallback: 'WhatsApp',
                      ),
                    ),
                    'viber' => (
                      Icons.call_rounded,
                      shellTr(context, 'notif_ch_viber', fallback: 'Viber'),
                    ),
                    _ => (
                      Icons.notifications_active_outlined,
                      shellTr(context, 'notif_ch_push', fallback: 'Push'),
                    ),
                  };
                  final statusText = !enabled
                      ? shellTr(
                          context,
                          'notif_ch_pending_setup',
                          fallback: 'Off',
                        )
                      : platformEnabled
                      ? shellTr(context, 'notif_ch_live', fallback: 'Active')
                      : shellTr(
                          context,
                          'notif_ch_enabled_pending',
                          fallback: 'Enabled · pending',
                        );
                  final subtitle = hint.isNotEmpty
                      ? '$hint · $statusText'
                      : statusText;

                  return ListTile(
                    dense: true,
                    leading: Icon(icon, color: enabled ? p.primary : p.muted),
                    title: Text(label),
                    subtitle: Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: p.muted),
                    ),
                    onTap: !isLiveConnected || key == 'push'
                        ? null
                        : () async {
                            final handle = await _promptHandle(
                              context,
                              key,
                              label,
                            );
                            if (handle == null || handle.isEmpty) return;
                            await onToggle(key, true, handle);
                          },
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isLiveConnected && key != 'push' && hint.isNotEmpty)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 16,
                              color: p.muted,
                            ),
                            onPressed: () async {
                              final handle = await _promptHandle(
                                context,
                                key,
                                label,
                              );
                              if (handle == null || handle.isEmpty) return;
                              await onToggle(key, enabled, handle);
                            },
                          ),
                        Switch.adaptive(
                          value: enabled,
                          onChanged: !isLiveConnected
                              ? null
                              : (val) async {
                                  String? handle;
                                  if (val && key != 'push' && hint.isEmpty) {
                                    handle = await _promptHandle(
                                      context,
                                      key,
                                      label,
                                    );
                                    if (handle == null || handle.isEmpty) {
                                      return;
                                    }
                                  }
                                  await onToggle(key, val, handle);
                                },
                        ),
                      ],
                    ),
                  );
                })
                .toList(growable: false),
          ),
        ),
      ],
    );
  }
}

class _FeedNotificationsSection extends ConsumerStatefulWidget {
  final bool isLiveConnected;

  const _FeedNotificationsSection({required this.isLiveConnected});

  @override
  ConsumerState<_FeedNotificationsSection> createState() =>
      _FeedNotificationsSectionState();
}

class _FeedNotificationsSectionState
    extends ConsumerState<_FeedNotificationsSection> {
  String _feedMode = 'important_only';
  bool _quietHoursEnabled = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.isLiveConnected) {
      Future<void>.microtask(_load);
    }
  }

  Future<void> _load() async {
    try {
      final res = await ref
          .read(mobileApiClientProvider)
          .fetchNotificationPreferences();
      final prefs = res['preferences'];
      if (!mounted || prefs is! Map) return;
      final mode = prefs['feedMode']?.toString();
      final quiet = prefs['quietHoursEnabled'];
      setState(() {
        if (mode == 'important_only' || mode == 'all' || mode == 'off') {
          _feedMode = mode!;
        }
        if (quiet is bool) {
          _quietHoursEnabled = quiet;
        }
      });
    } catch (_) {
      // Keep safe defaults when endpoint or session is unavailable.
    }
  }

  Future<void> _update({String? feedMode, bool? quietHoursEnabled}) async {
    if (_busy) return;
    final prevMode = _feedMode;
    final prevQuiet = _quietHoursEnabled;
    setState(() {
      _busy = true;
      if (feedMode != null) _feedMode = feedMode;
      if (quietHoursEnabled != null) _quietHoursEnabled = quietHoursEnabled;
    });

    if (!widget.isLiveConnected) {
      setState(() => _busy = false);
      return;
    }

    try {
      await ref
          .read(mobileApiClientProvider)
          .updateNotificationPreferences(
            feedMode: feedMode,
            quietHoursEnabled: quietHoursEnabled,
          );
    } catch (err) {
      if (mounted) {
        setState(() {
          _feedMode = prevMode;
          _quietHoursEnabled = prevQuiet;
        });
        ref.read(ertadFeedbackProvider.notifier).showError(err);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          shellTr(
            context,
            'feed_notif_title',
            fallback: 'Feed notifications',
          ),
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: p.muted),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment<String>(
                value: 'important_only',
                label: Text(
                  shellTr(
                    context,
                    'feed_notif_important',
                    fallback: 'Important',
                  ),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment<String>(
                value: 'all',
                label: Text(
                  shellTr(context, 'feed_notif_all', fallback: 'All'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment<String>(
                value: 'off',
                label: Text(
                  shellTr(context, 'feed_notif_off', fallback: 'Off'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            selected: <String>{_feedMode},
            onSelectionChanged: _busy
                ? null
                : (sel) {
                    if (sel.isEmpty || sel.first == _feedMode) return;
                    HapticFeedback.selectionClick();
                    _update(feedMode: sel.first);
                  },
          ),
        ),
        const SizedBox(height: 8),
        ErtadSurfaceCard(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: SwitchListTile(
            dense: true,
            secondary: Icon(
              Icons.bedtime_outlined,
              color: _quietHoursEnabled ? p.primary : p.muted,
            ),
            title: Text(
              shellTr(
                context,
                'feed_quiet_hours',
                fallback: 'Quiet hours (22:00–09:00)',
              ),
            ),
            subtitle: Text(
              shellTr(
                context,
                'feed_quiet_hours_sub',
                fallback: 'Defer non-urgent feed alerts overnight',
              ),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: p.muted),
            ),
            value: _quietHoursEnabled,
            onChanged: _busy
                ? null
                : (val) {
                    HapticFeedback.selectionClick();
                    _update(quietHoursEnabled: val);
                  },
          ),
        ),
      ],
    );
  }
}
