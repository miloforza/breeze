// 0.6.46: "Report a problem". Shared by the interface and the Windows main process.
export const REPORT_URL = 'https://breeze-cloud.gustavray42.workers.dev/v1/reports';
export const MAX_REPORT_LOG_CHARS = 240_000;

/** Removes link parameters (stream signatures, pairing codes), tokens, passwords, emails and IP addresses. Matches Android's BugReport.redact. */
export function redactReport(text) {
  return String(text ?? '')
    .replace(/(https?:\/\/[^\s?#"'<>]+)[?#][^\s"'<>]*/g, '$1?[…]')
    .replace(/(bearer\s+)[A-Za-z0-9._~+/=-]+/gi, '$1[redacted]')
    .replace(/("[a-z_]*(?:token|password|secret|cookie)[a-z_]*"\s*:\s*")[^"]*/gi, '$1[redacted]')
    .replace(/((?:token|password|secret|cookie)[a-z_]*\s*[=:]\s*)[^\s,;&"']+/gi, '$1[redacted]')
    .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, '[email]')
    .replace(/\b\d{1,3}(?:\.\d{1,3}){3}\b/g, '[ip]');
}

export function trimReportLogs(text, max = MAX_REPORT_LOG_CHARS) {
  return text.length <= max ? text : `[…earlier lines trimmed…]\n${text.slice(text.length - max)}`;
}

/** A small in-memory log of recent lines, newest last. Nothing is written to disk. */
export function createLogRing(limit = 400) {
  const lines = [];
  const format = value => {
    if (value instanceof Error) return `${value.name}: ${value.message}${value.stack ? `\n${value.stack.split('\n').slice(1, 6).join('\n')}` : ''}`;
    if (typeof value === 'string') return value;
    try { return JSON.stringify(value); } catch { return String(value); }
  };
  return {
    add(level, ...values) {
      const line = `${new Date().toISOString()} ${level} ${values.map(format).join(' ')}`.slice(0, 2000);
      lines.push(line);
      if (lines.length > limit) lines.splice(0, lines.length - limit);
    },
    text() { return lines.join('\n'); },
    get size() { return lines.length; }
  };
}

/** Records console warnings/errors, uncaught errors and rejected promises into a ring without changing what the console shows. */
export function captureConsole(ring, target = globalThis) {
  for (const level of ['warn', 'error', 'info']) {
    const original = target.console?.[level];
    if (typeof original !== 'function' || original.__breezeCaptured) continue;
    const wrapped = function (...values) { try { ring.add(level.toUpperCase(), ...values); } catch {} return original.apply(this, values); };
    wrapped.__breezeCaptured = true;
    target.console[level] = wrapped;
  }
  if (typeof target.addEventListener === 'function') {
    target.addEventListener('error', event => ring.add('UNCAUGHT', event.error || event.message || 'error'));
    target.addEventListener('unhandledrejection', event => ring.add('REJECTED', event.reason ?? 'unhandled rejection'));
  }
  return ring;
}
