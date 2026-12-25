import '../../src/json.dart';

/// Breeze Cloud account, sync, pairing and profile actions surfaced in
/// Settings. Desktop wires this to `Cloud` + `LibrarySync`; tests use fakes.
/// Never point it at real user accounts while testing.
abstract interface class BreezeCloudActions {
  Future<void> signIn(String email, String password);

  /// Creates an account and returns its one-time backup codes. New accounts
  /// need an invite.
  Future<List<String>> register(
    String email,
    String password,
    String displayName, {
    String inviteCode = '',
  });
  Future<void> signOut();

  /// Two-way library sync; returns a short status message.
  Future<String> syncNow();
  Future<Json> backupCodes();

  /// Replaces the backup codes; the old ones stop working.
  Future<List<String>> regenerateBackupCodes(String password);

  /// The codes this device kept, once the server agrees with [password]. Empty
  /// with none, or when another device replaced them.
  Future<List<String>> savedBackupCodes(String password);

  /// False when this device has no safe place for them.
  Future<bool> keepBackupCodes(List<String> codes);

  /// Sets a new password with one backup code, then signs in.
  Future<void> resetPassword(String email, String code, String password);

  /// Starts "sign in with another device"; returns `{userCode, deviceCode}`.
  Future<Json> startPairing();

  /// Polls a pairing started on this device; true once signed in.
  Future<bool> pollPairing(String deviceCode);
  /// Returns the name of the device that may now sign in.
  Future<String> approvePairing(String userCode);
  Future<List<Json>> devices();
  Future<void> renameDevice(String id, String name);

  /// Signs another device out. This one leaves with [signOut].
  Future<void> removeDevice(String id);

  /// Signs every other device out as well, unless [keepDevices]. Returns how
  /// many the server signed out.
  Future<int> changePassword(
    String current,
    String next, {
    bool keepDevices = false,
  });

  /// Writes a profile backup and returns its file path.
  Future<String> exportProfile();
  Future<void> importProfile(String path);

  /// The same backup as bytes, for a phone's own "Save to…" picker.
  Future<List<int>> profileBytes();
}
