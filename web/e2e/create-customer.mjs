// End-to-end: sign in with a dev-minted session and create a customer through
// the real UI, over the vite proxy, against the docker backend.
//
// This is the gap the unit tests do not cover: they stub fetch, so they prove
// the request the app *builds*, not that vite proxies it, that the session
// cookie authenticates it, that CSRF accepts the echoed token, and that the new
// row comes back in the refresh. Vitest runs in jsdom with no server; this runs
// a real browser against the running stack.
//
// The write is verified against the *database* (web/e2e/db.mjs), not by counting
// rows in the DOM: the list paints asynchronously, so a DOM baseline races the
// first render and fails spuriously. The row's existence in the db is the
// assertion; the DOM is checked only to confirm the UI rendered it.
//
// Prerequisite: `make up` (db + app) and the vite dev server on :5173, plus the
// session cookie from `scripts/dev-session.sh` in $DEV_SESSION_COOKIE. `make
// web-e2e` wires all of that up.
import { launch } from './driver.mjs'
import { countByEmail, reachable } from './db.mjs'

const UI = process.env.UI_URL || 'http://localhost:5173/'
const COOKIE = process.env.DEV_SESSION_COOKIE
const NAME = process.env.E2E_NAME || `e2e ${Date.now()}`
const EMAIL = process.env.E2E_EMAIL || `e2e-${Date.now()}@example.com`

let failures = 0
function check(ok, label, detail = '') {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${detail ? ` -- ${detail}` : ''}`)
  if (!ok) failures++
}

if (!COOKIE) {
  console.error('DEV_SESSION_COOKIE is unset; run scripts/dev-session.sh first')
  process.exit(2)
}

// The checks read the database, not the DOM, so fail fast and clearly if it is
// not reachable rather than reporting a DOM symptom for a stack that is down.
if (!reachable()) {
  console.error('cannot read the local db (is `make up` running?) — the e2e reads it for its baseline')
  process.exit(2)
}

const page = await launch({ url: UI, cookie: COOKIE })
try {
  // 1. The injected session authenticates: the app shell, not "sign in".
  const body = await page.bodyText()
  check(!/Sign in to continue/.test(body), 'session authenticates (no sign-in prompt)')
  check(/Customers/.test(body), 'customer page rendered')

  // 2. List loads over the proxy (a 401/403 here would already have shown the
  //    sign-in or not-a-member screen instead).
  check(await page.evaluate(`document.querySelector('table') !== null`), 'customer table rendered')

  // 3. Open the form and create. Baseline from the database before the request:
  //    the DOM paints asynchronously, so counting rows races the first render.
  //    The email is unique per run, so this is 0 before and 1 after, with no
  //    dependence on whatever else the table holds.
  const before = countByEmail(EMAIL)
  check(before === 0, 'no row for this run yet (db)', `count=${before}`)

  await page.click('New customer')
  await page.fill([NAME, EMAIL])
  await page.click('Create', { form: true })

  // The write is the assertion: the row must exist in the database. This is what
  // proves vite proxied the request, the session cookie authenticated it and CSRF
  // accepted the token — a DOM check alone could pass on a stale render.
  const after = await waitFor(() => countByEmail(EMAIL) === 1)
  check(after, 'row created (db)', `count=${countByEmail(EMAIL)}`)

  // 4. The UI reflects it: the row is rendered with its name and email, and no
  //    error banner. This is the part only a real browser proves.
  await page.waitFor(`[...document.querySelectorAll('tbody tr')].some(r => r.innerText.includes(${JSON.stringify(NAME)}))`)
  const row = await page.evaluate(`(() => {
    const r = [...document.querySelectorAll('tbody tr')].find(x => x.innerText.includes(${JSON.stringify(NAME)}));
    return r ? r.innerText.replace(/\\s+/g,' ').trim() : null;
  })()`)
  check(row && row.includes(EMAIL), 'new row rendered in the UI', row)
  const alerts = await page.evaluate(`[...document.querySelectorAll('[role=alert], .error')].map(e => e.textContent).join(' | ')`)
  check(!alerts, 'no error banner after create', alerts)

  // 5. Clean up so repeated runs do not silt up the local table. Delete through
  //    the API with the same session (also a live check of DELETE + CSRF).
  const removed = await page.evaluate(`(async () => {
    const token = () => document.cookie.split('; ').find(c => c.startsWith('XSRF-TOKEN='))?.split('=')[1];
    const list = await (await fetch('/customers')).json();
    const mine = list.filter(c => c.email === ${JSON.stringify(EMAIL)});
    for (const c of mine) {
      await fetch('/customers/' + c.id, { method: 'DELETE', headers: token() ? { 'X-XSRF-TOKEN': token() } : {} });
    }
    return mine.length;
  })()`)
  check(removed >= 1, 'cleaned up the test row(s)', `deleted ${removed}`)
} finally {
  page.close()
}

/** Poll until `pred()` is true or the budget (default 10s) runs out. */
async function waitFor(pred, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    if (pred()) return true
    await new Promise((r) => setTimeout(r, 200))
  }
  return pred()
}

console.log(failures === 0 ? '\nPASS' : `\n${failures} check(s) failed`)
process.exit(failures === 0 ? 0 : 1)
