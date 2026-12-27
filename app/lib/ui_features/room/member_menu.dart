// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';

typedef MemberMenuGroups = ({
  List<Widget> general,
  List<Widget> moderation,
  List<Widget> administration,
});

Future<T?> showMemberMenu<T>(
  BuildContext context, {
  required String name,
  String? address,
  required MemberMenuGroups Function(BuildContext) actions,
}) => showAnchoredPanel<T>(
  context: context,
  preferSide: true,
  showTip: true,
  width: AppDimens.actionMenuWidth,
  title: name,
  builder: (menuContext) {
    final groups = actions(menuContext);
    final l = menuContext.l10n;
    return ListTileTheme.merge(
      dense: true,
      minTileHeight: AppDimens.actionMenuRowHeight,
      minLeadingWidth: 24,
      horizontalTitleGap: 10,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      visualDensity: const VisualDensity(vertical: -1.5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            minTileHeight: address == null ? null : 58,
            title: Text(
              name,
              style: Theme.of(menuContext).textTheme.titleSmall,
            ),
            subtitle: address == null
                ? null
                : Text(
                    address,
                    style: TextStyle(
                      color: menuContext.appColors.textSecondary,
                    ),
                  ),
          ),
          ...groups.general,
          for (final (label, tiles) in [
            (l.roomModeration, groups.moderation),
            (l.roomAdministration, groups.administration),
          ])
            if (tiles.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(label, style: menuContext.appText.sectionHeader),
                ),
              ),
              ...tiles,
            ],
          const SizedBox(height: 8),
        ],
      ),
    );
  },
);

// Wait for the member menu to close before opening a second route.
Future<bool> confirmMemberAction(
  BuildContext context, {
  required String title,
  required String body,
  required String actionLabel,
}) async {
  await WidgetsBinding.instance.endOfFrame;
  if (!context.mounted) return false;
  return showConfirmationDialog(
    context,
    title: title,
    body: body,
    actionLabel: actionLabel,
    destructive: true,
  );
}
