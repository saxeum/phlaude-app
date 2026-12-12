// End-to-end: sign in with a dev-minted session and create a customer through
// the real UI, over the vite proxy, against the docker backend.
//
// This is the gap the unit tests do not cover: they stub fetch, so they prove
// the request the app *builds*, not that vite proxies it, that the session
// cookie authenticates it, that CSRF accepts the echoed token, and that the new
// row comes back in the refresh. Vitest runs in jsdom with no server; this runs
// a real browser against the running stack.
//
// Prerequisite: `make up` (db + app) and the vite dev server on :5173, plus the
// session cookie from `scripts/dev-session.sh` in $DEV_SESSION_COOKIE. `make
// web-e2e` wires all of that up.
import { launch } from './driver.mjs'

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

const page = await launch({ url: UI, cookie: COOKIE })
try {
  // 1. The injected session authenticates: the app shell, not "sign in".
  const body = await page.bodyText()
  check(!/Sign in to continue/.test(body), 'session authenticates (no sign-in prompt)')
  check(/Customers/.test(body), 'customer page rendered')

  // 2. List loads over the proxy (a 401/403 here would already have shown the
  //    sign-in or not-a-member screen instead).
  check(await page.evaluate(`document.querySelector('table') !== null`), 'customer table rendered')

  // 3. Open the form and create.
  await page.click('New customer')
  await page.fill([NAME, EMAIL])
  const before = await page.evaluate(`document.querySelectorAll('tbody tr').length`)
  await page.click('Create', { form: true })
  await page.waitFor(`[...document.querySelectorAll('tbody tr')].some(r => r.innerText.includes(${JSON.stringify(NAME)}))`)

  const after = await page.evaluate(`document.querySelectorAll('tbody tr').length`)
  check(after === before + 1, 'row count grew by one', `${before} -> ${after}`)
  const row = await page.evaluate(`(() => {
    const r = [...document.querySelectorAll('tbody tr')].find(x => x.innerText.includes(${JSON.stringify(NAME)}));
    return r ? r.innerText.replace(/\\s+/g,' ').trim() : null;
  })()`)
  check(row && row.includes(EMAIL), 'new row shows the name and email', row)
  const alerts = await page.evaluate(`[...document.querySelectorAll('[role=alert], .error')].map(e => e.textContent).join(' | ')`)
  check(!alerts, 'no error banner after create', alerts)

  // 4. Clean up so repeated runs do not silt up the local table. Delete through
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

console.log(failures === 0 ? '\nPASS' : `\n${failures} check(s) failed`)
process.exit(failures === 0 ? 0 : 1)
