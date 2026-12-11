import { useCallback, useEffect, useState } from 'react'
import * as api from './api.js'

// Owner-only team panel (#79): the member roster, pending invites, and an invite
// form. A panel, not a page — it sits under the customer table like the form.
// Everything here is enforced server-side; this only decides what to show.
export default function TeamPanel({ tenant, me }) {
  const [members, setMembers] = useState([])
  const [invites, setInvites] = useState([])
  const [error, setError] = useState('')
  const [email, setEmail] = useState('')
  const [role, setRole] = useState('member')
  const [busy, setBusy] = useState(false)

  // The two reads are independent and must not be coupled: a failure on one
  // (a transient 404 during a rollout, a blip) must not blank the other. With a
  // single Promise.all, a refused /invites hid the member roster entirely — the
  // owner could not see themselves in their own team. allSettled keeps each
  // half that succeeded and reports the half that did not.
  const load = useCallback(async () => {
    const [m, i] = await Promise.allSettled([
      api.members(tenant.id),
      api.invites(tenant.id),
    ])
    if (m.status === 'fulfilled') setMembers(m.value)
    if (i.status === 'fulfilled') setInvites(i.value)

    const failed = [m, i].find((r) => r.status === 'rejected')
    setError(failed ? failed.reason.message : '')
  }, [tenant.id])

  useEffect(() => {
    load()
  }, [load])

  async function sendInvite(event) {
    event.preventDefault()
    setBusy(true)
    try {
      await api.invite(tenant.id, { email: email.trim(), role })
      setEmail('')
      await load()
    } catch (problem) {
      setError(problem.message)
    } finally {
      setBusy(false)
    }
  }

  async function revoke(invite) {
    try {
      await api.revokeInvite(tenant.id, invite.id)
      await load()
    } catch (problem) {
      setError(problem.message)
    }
  }

  async function removeMember(member) {
    try {
      await api.removeMember(tenant.id, member.id)
      await load()
    } catch (problem) {
      setError(problem.message)
    }
  }

  return (
    <section className="team">
      <h2>Team — {tenant.name}</h2>

      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}

      <form className="form" onSubmit={sendInvite}>
        <label>
          Invite by email
          <input
            type="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="teammate@example.com"
          />
        </label>
        <label>
          Role
          <select value={role} onChange={(event) => setRole(event.target.value)}>
            <option value="member">member</option>
            <option value="owner">owner</option>
          </select>
        </label>
        <button type="submit" disabled={busy || !email.trim()}>
          Invite
        </button>
      </form>

      <h3>Members</h3>
      <table>
        <thead>
          <tr>
            <th>Email</th>
            <th>Role</th>
            <th />
          </tr>
        </thead>
        <tbody>
          {members.map((member) => {
            // The panel does not offer to remove you. The API refuses it too
            // (409), so this is the honest UI, not the guard.
            const isSelf = me != null && member.id === me.id
            return (
              <tr key={member.id}>
                <td>{member.email}</td>
                <td>{member.role}</td>
                <td className="actions">
                  {isSelf ? (
                    <span className="muted">you</span>
                  ) : (
                    <button onClick={() => removeMember(member)}>Remove</button>
                  )}
                </td>
              </tr>
            )
          })}
        </tbody>
      </table>

      <h3>Pending invites</h3>
      {invites.length === 0 ? (
        <p>No pending invites.</p>
      ) : (
        <table>
          <thead>
            <tr>
              <th>Email</th>
              <th>Role</th>
              <th />
            </tr>
          </thead>
          <tbody>
            {invites.map((invite) => (
              <tr key={invite.id}>
                <td>{invite.email}</td>
                <td>{invite.role}</td>
                <td className="actions">
                  <button onClick={() => revoke(invite)}>Revoke</button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </section>
  )
}
