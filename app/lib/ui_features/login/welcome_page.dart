// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// First-run onboarding. Mirrors monocles chat's swipeable welcome slides and
// Telegram Desktop's calm, centered intro before handing off to sign-in or
// account creation.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/login/account_type_page.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/login/monocles_restore.dart';
import 'package:resonchat/ui_features/resonchat_logo.dart';

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  static const _pageCount = 3;
  final _controller = PageController();
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_page >= _pageCount - 1) return;
    final target = _page + 1;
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

  void _previous() {
    if (_page <= 0) return;
    final target = _page - 1;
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

  Future<void> _restoreBackup() async {
    final restore = await pickMonoclesBackup(context);
    if (restore == null) return;
    if (!mounted) {
      await restore.close();
      return;
    }
    await Navigator.of(context).push(
      AppPageRoute<void>(
        builder: (_) =>
            LoginPage(initialUserId: restore.jid, pendingRestore: restore),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    return PopScope(
      canPop: _page == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _previous();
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
                            _ReadySlide(desktop: desktop),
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
                  onNext: _next,
                  onCreateAccount: _createAccount,
                  onSignIn: _signIn,
                  onRestoreBackup: _restoreBackup,
                ),
              ],
            ),
            if (_page > 0)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: BackButton(onPressed: _previous),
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
          Container(
            width: 128,
            height: 128,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: const ResonChatLogo(size: 84),
          ),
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
          Container(
            width: 112,
            height: 112,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: const ResonChatLogo(size: 72),
          ),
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
    required this.onRestoreBackup,
  });

  final int page;
  final int pageCount;
  final bool desktop;
  final VoidCallback onNext;
  final VoidCallback onCreateAccount;
  final VoidCallback onSignIn;
  final VoidCallback onRestoreBackup;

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
    final buttonStyle = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(50),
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
                  AnimatedSize(
                    duration: motionDuration(
                      context,
                      Md3Motion.fastSpatialDuration,
                    ),
                    curve: motionCurve(context, Md3Motion.fastSpatial),
                    alignment: Alignment.topCenter,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (last) ...[
                          FilledButton(
                            style: buttonStyle,
                            onPressed: onCreateAccount,
                            child: Text(l10n.createAccount),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(50),
                            ),
                            onPressed: onSignIn,
                            child: Text(l10n.onboardingSignIn),
                          ),
                        ] else
                          FilledButton(
                            style: buttonStyle,
                            onPressed: onNext,
                            child: Text(l10n.nextAction),
                          ),
                        const SizedBox(height: 2),
                        TextButton.icon(
                          key: const ValueKey('restore-monocles-backup'),
                          onPressed: onRestoreBackup,
                          icon: const Icon(Icons.restore),
                          label: Text(l10n.restoreMonoclesBackup),
                        ),
                      ],
                    ),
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
