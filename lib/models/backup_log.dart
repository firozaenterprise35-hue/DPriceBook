/// One row of public.backup_logs (manual or auto backup).
class BackupLog {
  final String id;
  final String backupType; // manual | auto
  final String fileName;
  final String storagePath;
  final int modelCount;
  final int sizeBytes;
  final String status; // success | failed
  final String error;
  final DateTime? createdAt;

  const BackupLog({
    required this.id,
    this.backupType = 'manual',
    this.fileName = '',
    this.storagePath = '',
    this.modelCount = 0,
    this.sizeBytes = 0,
    this.status = 'success',
    this.error = '',
    this.createdAt,
  });

  bool get isSuccess => status == 'success';

  factory BackupLog.fromJson(Map<String, dynamic> json) {
    return BackupLog(
      id: (json['id'] ?? '').toString(),
      backupType: (json['backup_type'] ?? 'manual').toString(),
      fileName: (json['file_name'] ?? '').toString(),
      storagePath: (json['storage_path'] ?? '').toString(),
      modelCount: (json['model_count'] as num?)?.toInt() ?? 0,
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      status: (json['status'] ?? 'success').toString(),
      error: (json['error'] ?? '').toString(),
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }
}
