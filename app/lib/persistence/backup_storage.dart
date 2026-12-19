// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

export 'package:resonchat/persistence/backup_storage_stub.dart'
    if (dart.library.io) 'package:resonchat/persistence/backup_storage_io.dart';
