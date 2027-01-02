// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Logical names shared by web and native storage. Native files add .sqlite3.
const globalDatabaseName = 'resonchat';
const accountDatabasePrefix = 'resonchat_';

/// Global and account databases evolve independently.
const int globalSchemaVersion = 1;

const int accountSchemaVersion = 1;

/// Cache and sticker-library changes do not alter exported history rows.
const int migrationSchemaVersion = 1;

/// Keep the SDK cache indexes, quota accounting and migration in sync.
const matrixMembersBox = 'box_room_members';
const matrixProfilesBox = 'box_user_profiles';
const matrixPresencesBox = 'box_presences';
const matrixCacheBoxes = {
  matrixMembersBox,
  matrixProfilesBox,
  matrixPresencesBox,
};
const matrixMemberFilter = "bucket='$matrixMembersBox'";
const matrixProfileFilter =
    "bucket IN ('$matrixProfilesBox','$matrixPresencesBox')";

/// Shared by all accounts. Settings use binary megabytes.
const defaultCacheLimitMb = 1024;
const bytesPerMb = 1024 * 1024;

/// Keep the byte count exactly representable on web.
const maxCacheLimitMb = 0x1fffffffffffff ~/ bytesPerMb;
const avatarThumbnailSide = 128;

/// Bound display memory independently of the encrypted, unmodified original.
const kBackgroundMaxSide = 1920;
const kBackgroundMaxBytes = 24 * bytesPerMb;
