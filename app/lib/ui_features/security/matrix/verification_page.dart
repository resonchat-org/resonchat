// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/key_verification.dart';

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';

Future<void> showMatrixVerification(
  BuildContext context,
  MatrixSession session,
  KeyVerification request,
) => AppNavigator.of(context).openTaskForResult<void>(
  DesktopTask.verification,
  (_) => MatrixVerificationPage(session, verification: request),
);

class MatrixVerificationPage extends ConsumerStatefulWidget {
  const MatrixVerificationPage(
    this.session, {
    super.key,
    required this.verification,
  });
  final MatrixSession session;
  final KeyVerification verification;
  @override
  ConsumerState<MatrixVerificationPage> createState() =>
      _MatrixVerificationPageState();
}

class _MatrixVerificationPageState extends ConsumerState<MatrixVerificationPage>
    with MatrixProfileActions<MatrixVerificationPage> {
  @override
  MatrixSession get session => widget.session;

  @override
  Widget build(BuildContext context) => ExpressiveScaffold(
    standalone: true,
    title: session.account.label,
    body: ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 32),
      children: [
        if (busy) const LinearProgressIndicator(),
        ExpressiveGroup(children: [..._verification(widget.verification)]),
      ],
    ),
  );

  Iterable<Widget> _verification(KeyVerification v) sync* {
    yield ListTile(title: Text(v.userId), subtitle: Text(v.deviceId ?? ''));
    switch (v.state) {
      case KeyVerificationState.askAccept:
        yield action(l10n.matrixAcceptVerification, v.acceptVerification);
        yield action(l10n.decline, v.rejectVerification);
      case KeyVerificationState.askChoice:
        yield action(
          l10n.matrixCompareCodes,
          () => v.continueVerification('m.sas.v1'),
        );
      case KeyVerificationState.askSSSS:
        yield prompt(
          l10n.matrixEnterRecoveryKey,
          (key) => v.openSSSS(keyOrPassphrase: key),
          secret: true,
        );
      case KeyVerificationState.askSas:
        final emoji = v.sasTypes.contains('emoji');
        yield ListTile(
          title: Text(
            emoji
                ? v.sasEmojis.map((e) => e.emoji).join(' ')
                : v.sasNumbers.join('  '),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          subtitle: Text(l10n.matrixCompareHint),
        );
        yield action(l10n.matrixCodesMatch, v.acceptSas);
        yield action(l10n.matrixCodesDiffer, v.rejectSas);
      case KeyVerificationState.done:
        yield ListTile(title: Text(l10n.matrixVerified));
      case KeyVerificationState.error:
        yield ListTile(title: Text(l10n.matrixVerificationFailed));
      default:
        yield action(l10n.matrixWaiting, () => v.cancel());
    }
  }
}
