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

async function call(path, init) {
  const res = await fetch(path, init)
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

const json = (customer) => ({
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify(customer)
})

export const list = () => call(PATH)
export const get = (id) => call(`${PATH}/${id}`)
export const create = (customer) => call(PATH, { method: 'POST', ...json(customer) })
export const update = (id, customer) =>
  call(`${PATH}/${id}`, { method: 'PUT', ...json(customer) })
export const remove = (id) => call(`${PATH}/${id}`, { method: 'DELETE' })
