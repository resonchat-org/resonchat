// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// First-run onboarding. Mirrors monocles chat's swipeable welcome slides and
// Telegram Desktop's calm, centered intro before handing off to sign-in or
// account creation.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/security_defaults.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/widgets/loading_overlay.dart';
import 'package:resonchat/ui_features/login/account_type_page.dart';
import 'package:resonchat/ui_features/login/auth_layout.dart';
import 'package:resonchat/ui_features/login/backup_restore.dart';
import 'package:resonchat/ui_features/login/login_page.dart';

class WelcomePage extends ConsumerStatefulWidget {
  const WelcomePage({super.key});

  @override
  ConsumerState<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends ConsumerState<WelcomePage>
    with BackupRestoreAction {
  static const _pageCount = 4;
  final _controller = PageController();
  int _page = 0;
  bool? _strict;
  bool _saving = false;
  bool _failed = false;
  bool? _pendingChoice;

  @override
  void initState() {
    super.initState();
    _security();
  }

  Future<void> _security([bool? choice]) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
      _pendingChoice = choice;
    });
    try {
      final db = ref.read(globalDatabaseProvider);
      final prefs = db.preferencesDao;
      if (choice != null) {
        await prefs.setStrictSecurity(choice);
        await refreshSecurityDefaults(db);
        if (mounted) ref.invalidate(automaticLinkPreviewsProvider);
      }
      _strict = choice ?? await prefs.strictSecurity();
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goToPage(int target) {
    if (target < 0 || target >= _pageCount) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.jumpToPage(target);
      return;
    }
    _controller.animateToPage(
      target,
      duration: kPageTransitionDuration,
      curve: Curves.easeOutCubic,
    );
  }

  void _signIn() => Navigator.of(context).pushNamed('/login');

  void _createAccount() =>
      Navigator.of(context)
          .push(AppPageRoute<void>(builder: (_) => const AccountTypePage()));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final desktop = AppLayout.isDesktop;
    return PopScope(
      canPop: _page == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goToPage(_page - 1);
      },
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: SafeArea(
                    bottom: false,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: PageView(
                          controller: _controller,
                          onPageChanged: (page) => setState(() => _page = page),
                          children: [
                            _WelcomeSlide(desktop: desktop),
                            _NetworkSlide(desktop: desktop),
                            _SecuritySlide(
                              desktop: desktop,
                              strict: _strict,
                              failed: _failed,
                              onChanged: _saving
                                  ? null
                                  : (value) =>
                                        _security(value ?? _pendingChoice),
                            ),
                            if (!_failed) _ReadySlide(desktop: desktop),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _ActionPanel(
                  page: _page,
                  pageCount: _pageCount,
                  desktop: desktop,
                  onNext: _failed && _page == 2
                      ? null
                      : () => _goToPage(_page + 1),
                  onCreateAccount: importingBackup ? null : _createAccount,
                  onSignIn: importingBackup ? null : _signIn,
                  restoreButton: restoreBackupButton(
                    onImported: () =>
                        Navigator.of(context)
                            .pushNamedAndRemoveUntil('/chats', (_) => false),
                    onPending: (restore) => Navigator.of(context).push(
                      AppPageRoute<void>(
                        builder: (_) => LoginPage(pendingRestore: restore),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_page > 0)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: BackButton(onPressed: () => _goToPage(_page - 1)),
                ),
              ),
            if (_saving && _page >= 2)
              const Positioned.fill(
                child: AbsorbPointer(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            if (backupImportWorking)
              Positioned.fill(
                child: LoadingOverlay(
                  semanticsLabel: context.l10n.migrationImporting,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SlideFrame extends StatelessWidget {
  const _SlideFrame({required this.desktop, required this.child});

  final bool desktop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(desktop ? 32 : 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: child,
        ),
      ),
    );
  }
}

class _WelcomeSlide extends StatelessWidget {
  const _WelcomeSlide({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _SlideFrame(
      desktop: desktop,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AuthBrandMark(),
          const SizedBox(height: 24),
          Text(
            l10n.onboardingWelcomeTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.onboardingWelcomeBody,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 28),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              _FeatureTile(
                icon: Icons.lock_outline,
                label: l10n.onboardingFeaturePrivate,
              ),
              _FeatureTile(
                icon: Icons.call_outlined,
                label: l10n.onboardingFeatureCalls,
              ),
              _FeatureTile(
                icon: Icons.public,
                label: l10n.onboardingFeatureOpen,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      width: 96,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppDimens.controlRadius),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 21, color: scheme.onSecondaryContainer),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NetworkSlide extends StatelessWidget {
  const _NetworkSlide({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _SlideFrame(
      desktop: desktop,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.hub_outlined,
              size: 34,
              color: scheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            l10n.onboardingNetworkTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            l10n.onboardingNetworkBody,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          _NetworkCard(
            icon: Icons.forum_outlined,
            title: l10n.protocolXmpp,
            address: l10n.onboardingXmppAddress,
            body: l10n.onboardingXmppBody,
          ),
          const SizedBox(height: 12),
          _NetworkCard(
            icon: Icons.grid_view_outlined,
            title: l10n.protocolMatrix,
            address: l10n.onboardingMatrixAddress,
            body: l10n.onboardingMatrixBody,
          ),
        ],
      ),
    );
  }
}

class _NetworkCard extends StatelessWidget {
  const _NetworkCard({
    required this.icon,
    required this.title,
    required this.address,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String address;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ExpressiveCard(
      padding: const EdgeInsets.all(16),
      color: scheme.surfaceContainerLow,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(AppDimens.controlRadius),
            ),
            child: Icon(icon, size: 22, color: scheme.onSecondaryContainer),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  address,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  body,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SecuritySlide extends StatelessWidget {
  const _SecuritySlide({
    required this.desktop,
    required this.strict,
    required this.failed,
    required this.onChanged,
  });

  final bool desktop;
  final bool? strict;
  final bool failed;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _SlideFrame(
      desktop: desktop,
      child: Column(
        children: [
          const SizedBox(height: 32),
          Icon(Icons.shield_outlined, color: scheme.primary, size: 52),
          const SizedBox(height: 16),
          Text(
            l.securityDefaults,
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          RadioGroup<bool>(
            groupValue: strict,
            onChanged: (value) => onChanged?.call(value),
            child: Column(
              children: [
                for (final value in [true, false])
                  ExpressiveCard(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: EdgeInsets.zero,
                    color: strict == value
                        ? scheme.secondaryContainer
                        : scheme.surfaceContainerLow,
                    child: RadioListTile<bool>(
                      value: value,
                      title: Text(
                        value ? l.strictSecurity : l.standardSecurity,
                      ),
                      subtitle: Text(
                        value ? l.strictSecurityHint : l.standardSecurityHint,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Text(
            l.securityDefaultsHint,
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          if (failed) ...[
            Text(
              l.securitySettingFailed,
              style: TextStyle(color: scheme.error),
            ),
            TextButton(
              onPressed: () => onChanged?.call(null),
              child: Text(l.retry),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReadySlide extends StatelessWidget {
  const _ReadySlide({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _SlideFrame(
      desktop: desktop,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AuthBrandMark(),
          const SizedBox(height: 24),
          Text(
            l10n.onboardingReadyTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.onboardingReadyBody,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionPanel extends StatelessWidget {
  const _ActionPanel({
    required this.page,
    required this.pageCount,
    required this.desktop,
    required this.onNext,
    required this.onCreateAccount,
    required this.onSignIn,
    required this.restoreButton,
  });

  final int page;
  final int pageCount;
  final bool desktop;
  final VoidCallback? onNext;
  final VoidCallback? onCreateAccount;
  final VoidCallback? onSignIn;
  final Widget restoreButton;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final onPanel = desktop ? scheme.primary : scheme.onPrimaryContainer;
    final inactive = desktop
        ? scheme.outlineVariant
        : scheme.onPrimaryContainer.withValues(alpha: 0.3);
    final last = page == pageCount - 1;
    final actions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (last) ...[
          FilledButton(
            onPressed: onCreateAccount,
            child: Text(l10n.createAccount),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: onSignIn,
            child: Text(l10n.onboardingSignIn),
          ),
        ] else
          FilledButton(onPressed: onNext, child: Text(l10n.nextAction)),
        const SizedBox(height: 2),
        restoreButton,
      ],
    );
    return Material(
      color: desktop ? scheme.surface : scheme.primaryContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 14, 24, desktop ? 24 : 18),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    label: l10n.onboardingPageIndicator(page + 1, pageCount),
                    child: ExcludeSemantics(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var index = 0; index < pageCount; index++)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: AnimatedContainer(
                                duration: motionDuration(context, kMotionBase),
                                curve: motionCurve(context, kMotionBaseCurve),
                                width: index == page ? 22 : 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: index == page ? onPanel : inactive,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
                    actions
                  else
                    AnimatedSize(
                      duration: Md3Motion.fastSpatialDuration,
                      curve: Md3Motion.fastSpatial,
                      alignment: Alignment.topCenter,
                      child: actions,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
