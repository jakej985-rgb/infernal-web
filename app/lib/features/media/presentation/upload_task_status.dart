import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../domain/upload_task.dart';

/// Shared visual mapping for upload queue states so the media page and admin
/// pages show the same colors/icons.
abstract final class UploadTaskStatusStyle {
  static Color colorFor(UploadTaskStatus status) => switch (status) {
    UploadTaskStatus.pending => InfernalColors.arcane,
    UploadTaskStatus.uploading => InfernalColors.info,
    UploadTaskStatus.uploaded => InfernalColors.success,
    UploadTaskStatus.failed => InfernalColors.error,
    UploadTaskStatus.cancelled => InfernalColors.textMuted,
  };

  static IconData iconFor(UploadTaskStatus status) => switch (status) {
    UploadTaskStatus.pending => Icons.schedule,
    UploadTaskStatus.uploading => Icons.cloud_upload_outlined,
    UploadTaskStatus.uploaded => Icons.cloud_done_outlined,
    UploadTaskStatus.failed => Icons.error_outline,
    UploadTaskStatus.cancelled => Icons.cancel_outlined,
  };
}
