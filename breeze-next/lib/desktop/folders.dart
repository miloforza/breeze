import 'dart:io';

typedef RunProgram =
    Future<ProcessResult> Function(String program, List<String> arguments);

/// Asks for a folder with the system's own dialog. Null when cancelled or when
/// no dialog is available; [missing] then says which of the two it was.
Future<({String? path, bool missing})> pickFolder(
  String title, {
  String start = '',
  RunProgram run = Process.run,
  bool? windows,
}) async {
  if (windows ?? Platform.isWindows) {
    // Quotes are doubled, so a folder name can never end the string.
    String quoted(String s) => "'${s.replaceAll("'", "''")}'";
    try {
      final result = await run('powershell', [
        '-NoProfile',
        '-STA',
        '-Command',
        '[Console]::OutputEncoding = [Text.Encoding]::UTF8; '
            'Add-Type -AssemblyName System.Windows.Forms; '
            r'$d = New-Object System.Windows.Forms.FolderBrowserDialog; '
            '\$d.Description = ${quoted(title)}; '
            '\$d.SelectedPath = ${quoted(start)}; '
            r'$d.ShowNewFolderButton = $true; '
            r"if ($d.ShowDialog() -eq 'OK') { Write-Output $d.SelectedPath }",
      ]);
      final path = '${result.stdout}'.trim();
      return (
        path: result.exitCode == 0 && path.isNotEmpty ? path : null,
        missing: result.exitCode != 0,
      );
    } catch (_) {
      return (path: null, missing: true);
    }
  }
  final from = start.isEmpty ? '.' : start;
  for (final (program, arguments) in [
    ('kdialog', ['--title', title, '--getexistingdirectory', from]),
    (
      'zenity',
      ['--file-selection', '--directory', '--title=$title', '--filename=$from/'],
    ),
  ]) {
    try {
      final result = await run(program, arguments);
      final path = '${result.stdout}'.trim();
      if (result.exitCode == 0 && path.isNotEmpty) {
        return (path: path, missing: false);
      }
      if (result.exitCode == 1) return (path: null, missing: false);
    } catch (_) {
      // Not installed: try the next one.
    }
  }
  return (path: null, missing: true);
}

/// Whether Breeze can really save files in [folder].
Future<bool> canWriteTo(Directory folder) async {
  final probe = File(
    '${folder.path}${Platform.pathSeparator}.breeze-${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    await folder.create(recursive: true);
    await probe.writeAsString('breeze', flush: true);
    await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}
