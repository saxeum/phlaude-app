// Read the local docker MySQL directly — the same database the backend uses.
//
// The e2e must not infer state from the DOM. The customer list paints
// asynchronously, so counting `tbody tr` races the first render: a baseline read
// before the list settles sees 1 against 2 real rows and the "grew by one" check
// fails spuriously. The database is the source of truth and cannot race.
//
// Local-only by construction: it talks to the compose `db` service, which holds
// disposable development data. Never point this at RDS.
import { execFileSync } from 'node:child_process'

/** Run one SQL statement against the compose db and return stdout, trimmed.
 *  `-N -B` gives tab-separated, no-headers output — the parseable form. */
export function q(sql) {
  return execFileSync(
    'docker',
    ['compose', 'exec', '-T', 'db', 'mysql', '-N', '-B', '-u', 'phlaude', '-pphlaude', 'phlaude', '-e', sql],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] } // stderr dropped: it only holds the password warning
  ).trim()
}

/** How many customers hold this email. The e2e uses a unique email per run, so
 *  this is a clean 0/1 signal with no dependence on other rows in the table. */
export function countByEmail(email) {
  const quoted = `'${email.replace(/'/g, "''")}'`
  return Number(q(`SELECT COUNT(*) FROM customer WHERE email = ${quoted}`))
}

/** Assert the local stack is reachable before the UI is driven, so a failure is
 *  reported as "db down" rather than as a confusing DOM assertion. */
export function reachable() {
  try {
    q('SELECT 1')
    return true
  } catch {
    return false
  }
}
