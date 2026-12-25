/// "Report a problem": what may leave the phone, after redaction.
const maxReportLogChars = 240000;

/// Removes link parameters (stream signatures, pairing codes), tokens,
/// passwords, emails and IP addresses. Matches `public/bug-report.js`.
String redactReport(String text) => text
    .replaceAllMapped(
      RegExp(r'''(https?://[^\s?#"'<>]+)[?#][^\s"'<>]*'''),
      (m) => '${m[1]}?[…]',
    )
    .replaceAllMapped(
      RegExp(r'(bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false),
      (m) => '${m[1]}[redacted]',
    )
    .replaceAllMapped(
      RegExp(
        r'("[a-z_]*(?:token|password|secret|cookie)[a-z_]*"\s*:\s*")[^"]*',
        caseSensitive: false,
      ),
      (m) => '${m[1]}[redacted]',
    )
    .replaceAllMapped(
      RegExp(
        r'''((?:token|password|secret|cookie)[a-z_]*\s*[=:]\s*)[^\s,;&"']+''',
        caseSensitive: false,
      ),
      (m) => '${m[1]}[redacted]',
    )
    .replaceAll(
      RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'),
      '[email]',
    )
    .replaceAll(RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b'), '[ip]');

String trimReportLogs(String text, [int max = maxReportLogChars]) =>
    text.length <= max
    ? text
    : '[…earlier lines trimmed…]\n${text.substring(text.length - max)}';
