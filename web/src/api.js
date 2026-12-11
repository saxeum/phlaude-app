// The API is same-origin: CloudFront sends /customers to the service and this
// file sends everything relative, so there is no base URL to configure. In dev,
// vite.config.js proxies the same path to the local service.

const PATH = '/customers'

export class ApiError extends Error {
  constructor(status, message) {
    super(message)
    this.name = 'ApiError'
    this.status = status
  }
}

// Spring's CookieCsrfTokenRepository sets a JS-readable XSRF-TOKEN cookie; the
// matching header must be echoed back on state-changing requests, or they 403.
// A cross-site attacker can neither read the cookie nor set the header.
const csrfToken = () =>
  document.cookie
    .split('; ')
    .find((c) => c.startsWith('XSRF-TOKEN='))
    ?.split('=')[1]

async function call(path, init = {}) {
  const token = csrfToken()
  const res = await fetch(path, {
    ...init,
    headers: { ...init.headers, ...(token ? { 'X-XSRF-TOKEN': token } : {}) },
  })
  if (res.status === 204) return null

  const body = await res.text()
  if (!res.ok) {
    // Spring's body is {error, message, path}. Fall back to statusText so a
    // proxy's HTML page does not become the message.
    let message = res.statusText
    try {
      message = JSON.parse(body).message || message
    } catch {
      // not JSON; keep the status text
    }
    throw new ApiError(res.status, message)
  }

  return body ? JSON.parse(body) : null
}

// Session (#54). The backend does the OAuth dance; the app only needs to know who
// it is and how to leave. Both are full-page navigations, not fetch: sign-in leaves
// this page entirely, and logout is a POST the backend has to act on.
export const signInUrl = () => '/oauth2/authorization/google'

// Returns the signed-in user, or null when anonymous (the backend answers 401).
export async function me() {
  const res = await fetch('/me')
  if (res.status === 401) return null
  if (!res.ok) throw new ApiError(res.status, res.statusText)
  return res.json()
}

export async function signOut() {
  const token = csrfToken()
  await fetch('/logout', {
    method: 'POST',
    headers: token ? { 'X-XSRF-TOKEN': token } : {},
  })
}

const json = (customer) => ({
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify(customer)
})

// Session tenant switch (#77). PUT, so it needs the CSRF token like any write.
export const switchTenant = (tenantId) =>
  call('/session/tenant', { method: 'PUT', ...json({ tenantId }) })

// Team management (#76). All under /tenants/{id}; the server enforces owner-only.
const tenantPath = (id) => `/tenants/${id}`

export const members = (id) => call(`${tenantPath(id)}/members`)
export const removeMember = (id, userId) =>
  call(`${tenantPath(id)}/members/${userId}`, { method: 'DELETE' })
export const invites = (id) => call(`${tenantPath(id)}/invites`)
export const invite = (id, { email, role }) =>
  call(`${tenantPath(id)}/invites`, { method: 'POST', ...json({ email, role }) })
export const revokeInvite = (id, inviteId) =>
  call(`${tenantPath(id)}/invites/${inviteId}`, { method: 'DELETE' })

export const list = () => call(PATH)
export const get = (id) => call(`${PATH}/${id}`)
export const create = (customer) => call(PATH, { method: 'POST', ...json(customer) })
export const update = (id, customer) =>
  call(`${PATH}/${id}`, { method: 'PUT', ...json(customer) })
export const remove = (id) => call(`${PATH}/${id}`, { method: 'DELETE' })
