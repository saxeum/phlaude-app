import { beforeEach, describe, expect, it, vi } from 'vitest'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import App from './App.jsx'
import * as api from './api.js'

vi.mock('./api.js')

beforeEach(() => {
  vi.resetAllMocks()
  api.list.mockResolvedValue([])
  // Signed in by default; the signed-out case is covered below.
  api.me.mockResolvedValue({ email: 'datafabricz@gmail.com', name: 'Data Fabricz' })
  api.signInUrl.mockReturnValue('/oauth2/authorization/google')
  api.signOut.mockResolvedValue()
  // The team panel mounts for an owner, so keep its reads well-formed by default.
  api.members.mockResolvedValue([])
  api.invites.mockResolvedValue([])
})

describe('App', () => {
  it('says so when there are no customers', async () => {
    render(<App />)
    await screen.findByText('No customers yet.')
  })

  it('shows a failed load instead of an empty list', async () => {
    api.list.mockRejectedValue(new Error('upstream refused'))
    render(<App />)

    const alert = await screen.findByRole('alert')
    expect(alert.textContent).toBe('upstream refused')
  })

  it('creates a customer and reloads the list', async () => {
    api.list
      .mockResolvedValueOnce([])
      .mockResolvedValueOnce([{ id: 1, name: 'Ada', email: 'ada@example.com' }])
    api.create.mockResolvedValue({ id: 1, name: 'Ada', email: 'ada@example.com' })

    render(<App />)
    await screen.findByText('No customers yet.')

    fireEvent.click(screen.getByText('New customer'))
    fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'Ada' } })
    fireEvent.change(screen.getByLabelText('Email'), { target: { value: 'ada@example.com' } })
    fireEvent.click(screen.getByText('Create'))

    await waitFor(() =>
      expect(api.create).toHaveBeenCalledWith({ name: 'Ada', email: 'ada@example.com' })
    )
    await screen.findByText('Ada')
  })

  it('rejects a 101-character name before calling the API', async () => {
    render(<App />)
    await screen.findByText('No customers yet.')

    fireEvent.click(screen.getByText('New customer'))
    fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'a'.repeat(101) } })
    fireEvent.change(screen.getByLabelText('Email'), { target: { value: 'a@example.com' } })
    fireEvent.click(screen.getByText('Create'))

    await screen.findByText('Name is at most 100 characters')
    expect(api.create).not.toHaveBeenCalled()
  })

  it('accepts exactly 100 characters', async () => {
    api.create.mockResolvedValue({ id: 3, name: 'a'.repeat(100), email: 'a@example.com' })
    render(<App />)
    await screen.findByText('No customers yet.')

    fireEvent.click(screen.getByText('New customer'))
    fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'a'.repeat(100) } })
    fireEvent.change(screen.getByLabelText('Email'), { target: { value: 'a@example.com' } })
    fireEvent.click(screen.getByText('Create'))

    await waitFor(() => expect(api.create).toHaveBeenCalled())
  })

  it('rejects a malformed email before calling the API', async () => {
    render(<App />)
    await screen.findByText('No customers yet.')

    fireEvent.click(screen.getByText('New customer'))
    fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'Ada' } })
    fireEvent.change(screen.getByLabelText('Email'), { target: { value: 'not-an-email' } })
    fireEvent.click(screen.getByText('Create'))

    await screen.findByText('Email is not valid')
    expect(api.create).not.toHaveBeenCalled()
  })

  it('edits an existing customer through PUT', async () => {
    const existing = { id: 7, name: 'Alan', email: 'alan@example.com' }
    api.list
      .mockResolvedValueOnce([existing])
      .mockResolvedValueOnce([{ ...existing, name: 'Alan T.' }])
    api.update.mockResolvedValue({ ...existing, name: 'Alan T.' })

    render(<App />)
    await screen.findByText('Alan')

    fireEvent.click(screen.getByText('Edit'))
    fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'Alan T.' } })
    fireEvent.click(screen.getByText('Save'))

    await waitFor(() =>
      expect(api.update).toHaveBeenCalledWith(7, {
        name: 'Alan T.',
        email: 'alan@example.com'
      })
    )
    await screen.findByText('Alan T.')
  })

  it('deletes and reloads', async () => {
    const existing = { id: 7, name: 'Alan', email: 'alan@example.com' }
    api.list.mockResolvedValueOnce([existing]).mockResolvedValueOnce([])
    api.remove.mockResolvedValue(null)

    render(<App />)
    await screen.findByText('Alan')
    fireEvent.click(screen.getByText('Delete'))

    await waitFor(() => expect(api.remove).toHaveBeenCalledWith(7))
    await screen.findByText('No customers yet.')
  })

  it('shows sign-in when the session probe is 401', async () => {
    api.me.mockResolvedValue(null)
    // api.js is auto-mocked, so build a real Error carrying the status App checks.
    api.list.mockRejectedValue(Object.assign(new Error('Unauthorized'), { status: 401 }))

    render(<App />)

    await screen.findByText('Sign in to continue.')
    // getByText throws if absent, so a successful lookup is the assertion.
    screen.getByText('Sign in with Google')
    // A 401 is the signed-out state, not an error banner.
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('explains a signed-in non-member refused with 403', async () => {
    api.me.mockRejectedValue(Object.assign(new Error('Forbidden'), { status: 403 }))
    api.list.mockRejectedValue(Object.assign(new Error('Forbidden'), { status: 403 }))

    render(<App />)

    const alert = await screen.findByRole('alert')
    expect(alert.textContent).toContain('not a member of any team')
    // Not an error banner, and the customer table is not shown.
    expect(screen.queryByText('No customers yet.')).toBeNull()
  })

  it('explains the login_error redirect from a refused sign-in', async () => {
    // Both probes stay pending, so nothing async can set the refusal: the only
    // source of the message is the ?login_error the success handler appended.
    window.history.pushState({}, '', '/?login_error')
    try {
      api.me.mockReturnValue(new Promise(() => {}))
      api.list.mockReturnValue(new Promise(() => {}))

      render(<App />)

      expect((await screen.findByRole('alert')).textContent).toContain(
        'not a member of any team'
      )
    } finally {
      window.history.pushState({}, '', '/')
    }
  })

  it('shows the server message when a create is refused with 403', async () => {
    api.create.mockRejectedValue(
      Object.assign(new Error('You are not a member of any team yet.'), { status: 403 })
    )

    render(<App />)
    await screen.findByText('No customers yet.')

    fireEvent.click(screen.getByText('New customer'))
    fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'Ada' } })
    fireEvent.change(screen.getByLabelText('Email'), { target: { value: 'ada@example.com' } })
    fireEvent.click(screen.getByText('Create'))

    // A write refused for a non-member is explained, not silently dropped.
    expect((await screen.findByRole('alert')).textContent).toContain('not a member of any team')
  })

  it('hides the switcher when the user has a single tenant', async () => {
    api.me.mockResolvedValue({
      email: 'datafabricz@gmail.com',
      name: 'Data Fabricz',
      activeTenant: { id: 1, name: 'Solo Co', role: 'owner' },
      tenants: [{ id: 1, name: 'Solo Co', role: 'owner' }]
    })

    render(<App />)
    await screen.findByText('No customers yet.')

    // The active tenant is shown, but the <select> only appears with >1.
    screen.getByText('Solo Co')
    expect(screen.queryByLabelText('Active team')).toBeNull()
  })

  it('switches tenant and reloads when the user has several', async () => {
    api.me
      .mockResolvedValueOnce({
        email: 'datafabricz@gmail.com',
        name: 'Data Fabricz',
        activeTenant: { id: 1, name: 'First Co', role: 'owner' },
        tenants: [
          { id: 1, name: 'First Co', role: 'owner' },
          { id: 2, name: 'Second Co', role: 'member' }
        ]
      })
      .mockResolvedValueOnce({
        email: 'datafabricz@gmail.com',
        name: 'Data Fabricz',
        activeTenant: { id: 2, name: 'Second Co', role: 'member' },
        tenants: [
          { id: 1, name: 'First Co', role: 'owner' },
          { id: 2, name: 'Second Co', role: 'member' }
        ]
      })
    api.switchTenant.mockResolvedValue(null)

    render(<App />)
    await screen.findByText('No customers yet.')
    expect(api.list).toHaveBeenCalledTimes(1)

    fireEvent.change(screen.getByLabelText('Active team'), { target: { value: '2' } })

    await waitFor(() => expect(api.switchTenant).toHaveBeenCalledWith(2))
    // The list is reloaded for the new tenant, and the header follows.
    await waitFor(() => expect(api.list).toHaveBeenCalledTimes(2))
    // The header follows the switch ("Second Co" also appears as an <option>).
    expect(document.querySelector('.tenant-name').textContent).toBe('Second Co')
  })

  it('shows the team panel only to owners', async () => {
    api.me.mockResolvedValue({
      email: 'datafabricz@gmail.com',
      name: 'Data Fabricz',
      activeTenant: { id: 1, name: 'Solo Co', role: 'member' },
      tenants: [{ id: 1, name: 'Solo Co', role: 'member' }]
    })

    render(<App />)
    await screen.findByText('No customers yet.')

    // A member (not owner) sees no invite form.
    expect(screen.queryByLabelText('Invite by email')).toBeNull()
  })

  it('shows the team panel to an owner', async () => {
    api.me.mockResolvedValue({
      email: 'datafabricz@gmail.com',
      name: 'Data Fabricz',
      activeTenant: { id: 1, name: 'Solo Co', role: 'owner' },
      tenants: [{ id: 1, name: 'Solo Co', role: 'owner' }]
    })
    api.members.mockResolvedValue([])
    api.invites.mockResolvedValue([])

    render(<App />)
    await screen.findByText('No customers yet.')

    await screen.findByLabelText('Invite by email')
  })

  it('shows who is signed in and offers sign out', async () => {
    render(<App />)

    await screen.findByText('No customers yet.')
    screen.getByText('datafabricz@gmail.com')

    fireEvent.click(screen.getByText('Sign out'))
    await waitFor(() => expect(api.signOut).toHaveBeenCalled())
    await screen.findByText('Sign in to continue.')
  })
})
