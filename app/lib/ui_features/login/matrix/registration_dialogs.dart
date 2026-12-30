// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/registration.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

Future<void> openRegistrationLink(BuildContext context, Uri uri) async {
  try {
    if (uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      return;
    }
  } catch (_) {}
  if (context.mounted) {
    AppNotice.of(context).error(context.l10n.linkOpenFailed);
  }
}

Future<String?> registrationInput(
  BuildContext context,
  String label, {
  Widget? image,
  bool email = false,
}) {
  var value = '';
  return showAdaptiveForm<String>(
    size: FormSize.large,
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      void submit() {
        final input = value.trim();
        if (input.isNotEmpty && (!email || input.contains('@'))) {
          Navigator.pop(ctx, input);
        }
      }

      return AdaptiveDialog(
        title: Text(image == null ? label : ctx.l10n.registrationCaptchaTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ?image,
              TextField(
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: email
                    ? TextInputType.emailAddress
                    : TextInputType.text,
                decoration: InputDecoration(labelText: label),
                onChanged: (v) => value = v,
                onSubmitted: (_) => submit(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.l10n.cancel),
          ),
          TextButton(onPressed: submit, child: Text(ctx.l10n.continueAction)),
        ],
      );
    },
  );
}

class MatrixRegistrationDialogs implements RegistrationPrompts {
  MatrixRegistrationDialogs(this.context);
  final BuildContext context;

  @override
  Future<String?> token() async => context.mounted
      ? registrationInput(context, context.l10n.registrationToken)
      : null;

  @override
  Future<String?> email() async => context.mounted
      ? registrationInput(context, context.l10n.registrationEmail, email: true)
      : null;

  @override
  Future<bool> confirmEmail(String address) async {
    if (!context.mounted) return false;
    return _confirm(address, context.l10n.registrationCheckEmail);
  }

  @override
  Future<bool> browser(Uri url) async {
    if (!context.mounted) return false;
    return _confirm(
      url.host,
      context.l10n.registrationBrowser,
      links: [(context.l10n.openInBrowser, url)],
    );
  }

  @override
  Future<bool> acceptTerms(Map<String, Object?> policies) async {
    if (!context.mounted) return false;
    final language = Localizations.localeOf(context).languageCode;
    final links = <(String, Uri)>[];
    for (final policy in policies.values) {
      if (policy is! Map) throw RegistrationFailure.verification;
      final text =
          policy[language] ??
          policy['en'] ??
          policy.values.whereType<Map>().firstOrNull;
      if (text case {'name': final String name, 'url': final String raw}) {
        final url = Uri.tryParse(raw);
        if (url != null &&
            url.scheme == 'https' &&
            url.host.isNotEmpty &&
            url.userInfo.isEmpty) {
          links.add((name, url));
          continue;
        }
      }
      throw RegistrationFailure.verification;
    }
    return _confirm(
      context.l10n.createAccount,
      context.l10n.registrationTerms,
      links: links,
      terms: true,
    );
  }

  Future<bool> _confirm(
    String title,
    String message, {
    List<(String, Uri)> links = const [],
    bool terms = false,
  }) async =>
      await showAdaptiveForm<bool>(
        size: FormSize.large,
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AdaptiveDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message),
                for (final (name, url) in links)
                  TextButton.icon(
                    icon: const Icon(Icons.open_in_new),
                    onPressed: () => openRegistrationLink(ctx, url),
                    label: Text(name),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(terms ? ctx.l10n.accept : ctx.l10n.continueAction),
            ),
          ],
        ),
      ) ??
      false;
}

String registrationFailureLabel(
  AppLocalizations l10n,
  RegistrationFailure failure,
) => switch (failure) {
  RegistrationFailure.passwordUnsupported => l10n.matrixPasswordUnsupported,
  RegistrationFailure.discovery => l10n.matrixDiscoveryFailed,
  RegistrationFailure.insecure => l10n.connectTls,
  RegistrationFailure.disabled => l10n.registrationNotSupported,
  RegistrationFailure.taken => l10n.registrationConflict,
  RegistrationFailure.username => l10n.matrixInvalidUsername,
  RegistrationFailure.weakPassword => l10n.registrationPasswordTooWeak,
  RegistrationFailure.limited => l10n.registrationPleaseWait,
  RegistrationFailure.verification => l10n.registrationVerificationFailed,
  RegistrationFailure.email => l10n.registrationEmailFailed,
  RegistrationFailure.unreachable => l10n.connectUnreachable,
  RegistrationFailure.failed => l10n.registrationFailed,
};
