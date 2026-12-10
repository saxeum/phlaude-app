import { afterEach, describe, expect, it, vi } from 'vitest'
import * as api from './api.js'

// Only fetch is stubbed: the test asserts the request the app makes, and how a
// real response (204, JSON error, HTML error) is turned into a value or an
// ApiError.
function respond(status, body = '') {
  return {
    ok: status >= 200 && status < 300,
    status,
    statusText: status === 400 ? 'Bad Request' : status === 502 ? 'Bad Gateway' : '',
    text: async () => body
  }
}

afterEach(() => {
  vi.restoreAllMocks()
})

describe('customers', () => {
  it('lists from the same-origin path', async () => {
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockResolvedValue(respond(200, '[{"id":1,"name":"Ada","email":"ada@example.com"}]'))

    await expect(api.list()).resolves.toEqual([
      { id: 1, name: 'Ada', email: 'ada@example.com' }
    ])
    const [path, init] = fetchMock.mock.calls[0]
    expect(path).toBe('/customers')
    // No XSRF-TOKEN cookie in the test, so no CSRF header is added to the read.
    expect(init.headers['X-XSRF-TOKEN']).toBeUndefined()
  })

  it('posts JSON to create', async () => {
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockResolvedValue(respond(201, '{"id":2,"name":"Grace","email":"grace@example.com"}'))

    await expect(
      api.create({ name: 'Grace', email: 'grace@example.com' })
    ).resolves.toEqual({ id: 2, name: 'Grace', email: 'grace@example.com' })

    const [path, init] = fetchMock.mock.calls[0]
    expect(path).toBe('/customers')
    expect(init.method).toBe('POST')
    expect(init.headers['content-type']).toBe('application/json')
    expect(JSON.parse(init.body)).toEqual({ name: 'Grace', email: 'grace@example.com' })
  })

  it('puts JSON to update', async () => {
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockResolvedValue(respond(200, '{"id":2,"name":"Grace H.","email":"grace@example.com"}'))

    await api.update(2, { name: 'Grace H.', email: 'grace@example.com' })

    const [path, init] = fetchMock.mock.calls[0]
    expect(path).toBe('/customers/2')
    expect(init.method).toBe('PUT')
  })

  it('resolves to null for the 204 of a delete', async () => {
    vi.spyOn(globalThis, 'fetch').mockResolvedValue(respond(204))

    await expect(api.remove(2)).resolves.toBeNull()
  })

  it('turns the API message into an ApiError', async () => {
    vi.spyOn(globalThis, 'fetch').mockResolvedValue(
      respond(
        400,
        '{"error":"Bad Request","message":"name: size must be between 1 and 100","path":"/customers"}'
      )
    )

    await expect(api.create({ name: '', email: 'a@b.c' })).rejects.toMatchObject({
      name: 'ApiError',
      status: 400,
      message: 'name: size must be between 1 and 100'
    })
  })

  it('falls back to the status text when the body is not the API\u0027s JSON', async () => {
    vi.spyOn(globalThis, 'fetch').mockResolvedValue(respond(502, '<html>Bad Gateway</html>'))

    await expect(api.list()).rejects.toMatchObject({
      name: 'ApiError',
      status: 502,
      message: 'Bad Gateway'
    })
  })

  it('echoes the XSRF-TOKEN cookie as a header on writes', async () => {
    document.cookie = 'XSRF-TOKEN=abc123'
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockResolvedValue(respond(201, '{"id":3,"name":"Lin","email":"lin@example.com"}'))

    await api.create({ name: 'Lin', email: 'lin@example.com' })

    const [, init] = fetchMock.mock.calls[0]
    expect(init.headers['X-XSRF-TOKEN']).toBe('abc123')
    document.cookie = 'XSRF-TOKEN=; expires=Thu, 01 Jan 1970 00:00:00 GMT'
  })

  it('sends no CSRF header when the cookie is absent', async () => {
    const fetchMock = vi
      .spyOn(globalThis, 'fetch')
      .mockResolvedValue(respond(204))

    await api.remove(1)

    const [, init] = fetchMock.mock.calls[0]
    expect(init.headers['X-XSRF-TOKEN']).toBeUndefined()
  })
})
