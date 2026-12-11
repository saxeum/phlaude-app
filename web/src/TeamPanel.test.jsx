import { beforeEach, describe, expect, it, vi } from 'vitest'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import TeamPanel from './TeamPanel.jsx'
import * as api from './api.js'

vi.mock('./api.js')

const tenant = { id: 5, name: 'Managed Co', role: 'owner' }

beforeEach(() => {
  vi.resetAllMocks()
  api.members.mockResolvedValue([
    { id: 1, email: 'owner@example.com', role: 'owner' }
  ])
  api.invites.mockResolvedValue([])
})

describe('TeamPanel', () => {
  it('lists the members of the active tenant', async () => {
    render(<TeamPanel tenant={tenant} />)
    await screen.findByText('owner@example.com')
    expect(api.members).toHaveBeenCalledWith(5)
  })

  it('sends an invite and reloads the lists', async () => {
    api.invite.mockResolvedValue({ id: 9, email: 'new@example.com', role: 'member' })
    render(<TeamPanel tenant={tenant} />)
    await screen.findByText('owner@example.com')

    fireEvent.change(screen.getByLabelText('Invite by email'), {
      target: { value: 'new@example.com' }
    })
    fireEvent.click(screen.getByText('Invite'))

    await waitFor(() =>
      expect(api.invite).toHaveBeenCalledWith(5, { email: 'new@example.com', role: 'member' })
    )
    // The panel reloads after the invite, so the second read sees the new state.
    await waitFor(() => expect(api.invites).toHaveBeenCalledTimes(2))
  })

  it('shows a conflict message when the invite is refused', async () => {
    api.invite.mockRejectedValue(
      Object.assign(new Error('already a member or already invited'), { status: 409 })
    )
    render(<TeamPanel tenant={tenant} />)
    await screen.findByText('owner@example.com')

    fireEvent.change(screen.getByLabelText('Invite by email'), {
      target: { value: 'dup@example.com' }
    })
    fireEvent.click(screen.getByText('Invite'))

    expect((await screen.findByRole('alert')).textContent).toContain('already invited')
  })

  it('removes a member', async () => {
    api.removeMember.mockResolvedValue(null)
    render(<TeamPanel tenant={tenant} />)
    await screen.findByText('owner@example.com')

    fireEvent.click(screen.getByText('Remove'))
    await waitFor(() => expect(api.removeMember).toHaveBeenCalledWith(5, 1))
  })

  it('does not offer to remove the signed-in owner from their own roster', async () => {
    // You are member 1 here (me.id === member.id): the row is shown, marked, and
    // carries no Remove button. The API refuses it too (409); this is the honest
    // UI, not the guard.
    api.members.mockResolvedValue([
      { id: 1, email: 'owner@example.com', role: 'owner' },
      { id: 2, email: 'mate@example.com', role: 'member' },
    ])
    render(<TeamPanel tenant={tenant} me={{ id: 1, email: 'owner@example.com' }} />)
    await screen.findByText('owner@example.com')

    // One Remove button — for the other member, not for you.
    expect(screen.getAllByText('Remove')).toHaveLength(1)
    expect(screen.getByText('you')).toBeTruthy()
  })

  it('offers Remove for every other member', async () => {
    api.members.mockResolvedValue([
      { id: 1, email: 'owner@example.com', role: 'owner' },
      { id: 2, email: 'mate@example.com', role: 'member' },
    ])
    render(<TeamPanel tenant={tenant} me={{ id: 1, email: 'owner@example.com' }} />)
    await screen.findByText('mate@example.com')

    fireEvent.click(screen.getByText('Remove'))
    await waitFor(() => expect(api.removeMember).toHaveBeenCalledWith(5, 2))
  })

  it('still shows the members when the invites read fails', async () => {
    // The regression: members and invites were one Promise.all, so a refused
    // /invites blanked the roster and an owner could not see themselves. The two
    // reads are independent now; the roster survives the invites failure, and the
    // failure is still reported.
    api.invites.mockRejectedValue(
      Object.assign(new Error('No such tenant.'), { status: 404 })
    )
    render(<TeamPanel tenant={tenant} />)

    await screen.findByText('owner@example.com')
    expect((await screen.findByRole('alert')).textContent).toContain('No such tenant')
  })

  it('revokes a pending invite', async () => {
    api.invites.mockResolvedValue([{ id: 9, email: 'pending@example.com', role: 'member' }])
    api.revokeInvite.mockResolvedValue(null)
    render(<TeamPanel tenant={tenant} />)
    await screen.findByText('pending@example.com')

    fireEvent.click(screen.getByText('Revoke'))
    await waitFor(() => expect(api.revokeInvite).toHaveBeenCalledWith(5, 9))
  })
})
