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

  it('shows who is signed in and offers sign out', async () => {
    render(<App />)

    await screen.findByText('No customers yet.')
    screen.getByText('datafabricz@gmail.com')

    fireEvent.click(screen.getByText('Sign out'))
    await waitFor(() => expect(api.signOut).toHaveBeenCalled())
    await screen.findByText('Sign in to continue.')
  })
})
