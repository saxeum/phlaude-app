import { spawn } from 'node:child_process'
import fs from 'node:fs'

// A tiny Chrome DevTools Protocol driver, enough to load the app against the
// local stack and act on it. No Playwright dependency: the repo already ships a
// headless Chromium in the developer's Playwright cache, and the four CDP calls
// this needs (create a target, attach, navigate, evaluate) are short enough to
// keep here rather than pull in a framework.
//
// The session is passed as a cookie cookie minted by scripts/dev-session.sh --
// the same row the app keeps for a real login. Nothing here fakes the backend.

/** Launch a headless Chromium (env CHROME, else the Playwright cache, else PATH)
 *  with a fresh profile and return a controller bound to one page. */
export async function launch({ url, cookie, headless = true, timeoutMs = 30000 } = {}) {
  const chrome = process.env.CHROME || findChrome()
  if (!chrome) throw new Error('no chromium found; set CHROME=/path/to/chrome')

  const port = 9000 + Math.floor(Math.random() * 1000)
  const profile = `/tmp/phlaude-e2e-${process.pid}`
  const args = [
    headless ? '--headless=new' : '--headless=none',
    '--no-sandbox',
    '--disable-gpu',
    '--no-first-run',
    '--noerrdialogs',
    `--remote-debugging-port=${port}`,
    `--user-data-dir=${profile}`,
    'about:blank'
  ]
  const proc = spawn(chrome, args, { stdio: 'ignore' })
  proc.on('error', (e) => { throw e })

  const base = `http://127.0.0.1:${port}`
  await waitFor(() => fetch(`${base}/json/version`).then((r) => r.ok).catch(() => false), timeoutMs)

  const { webSocketDebuggerUrl } = await (await fetch(`${base}/json/version`)).json()
  const ws = new WebSocket(webSocketDebuggerUrl)
  await new Promise((res, rej) => {
    ws.addEventListener('open', res, { once: true })
    ws.addEventListener('error', rej, { once: true })
  })

  let nextId = 0
  const pending = new Map()
  const events = []
  ws.addEventListener('message', (e) => {
    const m = JSON.parse(e.data)
    if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id) }
    else if (m.method) events.push(m)
  })
  const send = (method, params = {}, sessionId) =>
    new Promise((res) => {
      const id = ++nextId
      pending.set(id, res)
      ws.send(JSON.stringify({ id, method, params, sessionId }))
    })

  const { result: { targetId } } = await send('Target.createTarget', { url: 'about:blank' })
  const { result: { sessionId } } = await send('Target.attachToTarget', { targetId, flatten: true })
  const S = (method, params) => send(method, params, sessionId)

  await S('Page.enable')
  await S('Runtime.enable')
  await S('Network.enable')
  await S('Log.enable')

  // Scope the cookie to the vite origin by url: setting `domain` alone lands it
  // on :80 and the :5173 requests never see it.
  if (cookie) {
    await S('Network.setCookie', { name: 'SESSION', value: cookie, url: `${url}/`, httpOnly: true })
  }

  const page = {
    events,
    async goto(u = url) {
      await S('Page.navigate', { url: u })
      await new Promise((r) => setTimeout(r, 1500))
    },
    /** Evaluate an expression in the page and return its value (awaits promises). */
    async evaluate(expression) {
      const r = await S('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
      if (r.result?.exceptionDetails) {
        throw new Error(r.result.exceptionDetails.exception?.description || r.result.exceptionDetails.text)
      }
      return r.result?.result?.value
    },
    /** Wait until `expression` is truthy, or throw after timeoutMs. */
    async waitFor(expression, ms = 5000) {
      const end = Date.now() + ms
      while (Date.now() < end) {
        if (await page.evaluate(expression)) return
        await new Promise((r) => setTimeout(r, 100))
      }
      throw new Error(`timed out waiting for: ${expression}`)
    },
    text: (sel) => page.evaluate(`document.querySelector(${JSON.stringify(sel)})?.textContent ?? null`),
    bodyText: () => page.evaluate('document.body.innerText'),
    async click(text, { form = false } = {}) {
      // A bare <button> is type=submit, so text alone can hit Sign out before
      // the intended control. {form:true} restricts the search to the customer
      // form, {form:false} to everything else.
      const scope = form ? 'form ' : 'body '
      const ok = await page.evaluate(`(() => {
        const root = document.querySelector(${JSON.stringify(form ? 'form' : 'body')});
        if (!root) return false;
        const b = [...root.querySelectorAll('button')].find(x => x.textContent.trim() === ${JSON.stringify(text)});
        if (!b) return false;
        b.click(); return true;
      })()`)
      if (!ok) throw new Error(`no button "${text}" in ${scope.trim() || 'document'}`)
      await new Promise((r) => setTimeout(r, 300))
    },
    async fill(values) {
      await page.evaluate(`(() => {
        const set = (el, v) => {
          const d = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
          d.call(el, v);
          el.dispatchEvent(new Event('input', { bubbles: true }));
        };
        const inputs = [...document.querySelectorAll('form input')];
        const vals = ${JSON.stringify(values)};
        if (inputs.length < vals.length) throw new Error('not enough inputs');
        vals.forEach((v, i) => set(inputs[i], v));
      })()`)
    }
  }

  page.close = () => { try { ws.close() } catch {} ; try { proc.kill('SIGKILL') } catch {} }

  if (url) await page.goto(url)
  return page
}

function findChrome() {
  const globs = [
    `${process.env.HOME}/.cache/ms-playwright`,
    '/root/.cache/ms-playwright'
  ]
  const candidates = []
  for (const root of globs) {
    try {
      for (const d of fs.readdirSync(root)) {
        if (!d.startsWith('chromium-')) continue
        const p = `${root}/${d}/chrome-linux64/chrome`
        if (fs.existsSync(p)) candidates.push(p)
      }
    } catch {}
  }
  // Highest version number wins.
  candidates.sort()
  if (candidates.length) return candidates[candidates.length - 1]
  for (const c of ['/usr/bin/chromium', '/usr/bin/chromium-browser', '/usr/bin/google-chrome']) {
    if (fs.existsSync(c)) return c
  }
  return null
}

async function waitFor(fn, ms) {
  const end = Date.now() + ms
  while (Date.now() < end) {
    if (await fn()) return
    await new Promise((r) => setTimeout(r, 200))
  }
  throw new Error('timed out waiting for the debugger')
}
