// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

/// Start work only when the consumer mounts, so even an immediate failure
/// has a listener. Change [revision] to reload, not on incidental rebuilds.
class ReloadableBuilder<T> extends StatefulWidget {
  const ReloadableBuilder({
    super.key,
    required this.load,
    required this.builder,
    this.revision,
  });

  final Future<T> Function() load;
  final AsyncWidgetBuilder<T> builder;
  final Object? revision;

  @override
  State<ReloadableBuilder<T>> createState() => _ReloadableBuilderState<T>();
}

class _ReloadableBuilderState<T> extends State<ReloadableBuilder<T>> {
  late Future<T> _pending = Future.sync(widget.load);

  @override
  void didUpdateWidget(ReloadableBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) {
      _pending = Future.sync(widget.load);
    }
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<T>(future: _pending, builder: widget.builder);
}
