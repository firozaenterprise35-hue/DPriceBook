/// Signed-in user profile (public.profiles).
enum UserRole { owner, manager, retailer }

extension UserRoleX on UserRole {
  String get value => name;
  String get label {
    switch (this) {
      case UserRole.owner:
        return 'মালিক';
      case UserRole.manager:
        return 'ম্যানেজার';
      case UserRole.retailer:
        return 'রিটেইলার';
    }
  }

  /// Can edit prices.
  bool get canEdit => this == UserRole.owner || this == UserRole.manager;

  /// Can permanently delete (owner only). Manager delete = trash only.
  bool get canPermanentDelete => this == UserRole.owner;

  /// Can see DP. Retailers must NEVER see DP.
  bool get canSeeDp => this != UserRole.retailer;

  /// Can import / export / backup.
  bool get canImportExport => this != UserRole.retailer;
}

UserRole roleFromString(String? s) {
  switch (s) {
    case 'owner':
      return UserRole.owner;
    case 'manager':
      return UserRole.manager;
    default:
      return UserRole.retailer;
  }
}

class Profile {
  final String id;
  final String name;
  final String phone;
  final UserRole role;

  const Profile({
    required this.id,
    this.name = '',
    this.phone = '',
    this.role = UserRole.retailer,
  });

  factory Profile.fromJson(Map<String, dynamic> json) => Profile(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        phone: (json['phone'] ?? '').toString(),
        role: roleFromString(json['role']?.toString()),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'role': role.value,
      };
}
