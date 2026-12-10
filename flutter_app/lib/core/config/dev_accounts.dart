/// Default accounts for local (demo) mode, read at build time so no password
/// is ever in the repository:
///
///   flutter run -d chrome --dart-define-from-file=dev_accounts.json
///
/// dev_accounts.json is git-ignored; dev_accounts.example.json shows the shape.
/// An account is created only when its password is given.
class DevAccounts {
  const DevAccounts({this.adminEmail = 'johndeo@gmail.com', this.adminPassword = '', this.userEmail = 'catdeo@gmail.com', this.userPassword = ''});

  final String adminEmail;
  final String adminPassword;
  final String userEmail;
  final String userPassword;

  bool get any => adminPassword.isNotEmpty || userPassword.isNotEmpty;

  factory DevAccounts.fromEnvironment() => const DevAccounts(
        adminEmail: String.fromEnvironment('ADMIN_EMAIL', defaultValue: 'johndeo@gmail.com'),
        adminPassword: String.fromEnvironment('ADMIN_PASSWORD'),
        userEmail: String.fromEnvironment('USER_EMAIL', defaultValue: 'catdeo@gmail.com'),
        userPassword: String.fromEnvironment('USER_PASSWORD'),
      );
}
