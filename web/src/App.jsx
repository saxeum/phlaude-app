import { useCallback, useEffect, useState } from 'react'
import * as api from './api.js'
import CustomerForm from './CustomerForm.jsx'
import TeamPanel from './TeamPanel.jsx'

// The server sends a verified-but-unprovisioned identity here after sign-in
// (TenantSuccessHandler -> /?login_error). It is the one path where the user is
// authenticated but belongs to no team, and without this they land in the app
// shell and every action fails with no explanation. Read per mount, not at module
// load, so the URL is the one this render saw.
const cameFromLoginError = () =>
  new URLSearchParams(window.location.search).has('login_error')

export default function App() {
  const [customers, setCustomers] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [editing, setEditing] = useState(null) // null | {} (new) | customer
  const [user, setUser] = useState(undefined) // undefined = probing, null = signed out
  const [signedOut, setSignedOut] = useState(false)
  // Signed in, but no tenant to belong to: refused by the server, not an error.
  const [notAMember, setNotAMember] = useState(cameFromLoginError)
  // The active tenant and the caller's memberships, from /me. Undefined until the
  // probe resolves; the switcher shows only when there is more than one.
  const [activeTenant, setActiveTenant] = useState(null)
  const [tenants, setTenants] = useState([])

  const refresh = useCallback(async () => {
    try {
      setCustomers(await api.list())
      setError('')
      setSignedOut(false)
      // notAMember is deliberately not cleared here: it is seeded by the sign-in
      // refusal (?login_error) and, once set, only sign-out clears it. A member
      // never arrives with that flag, so there is nothing to re-evaluate.
    } catch (problem) {
      // A 401 means the session ended (or never began): show sign-in, not an error.
      if (problem.status === 401) {
        setSignedOut(true)
        setCustomers([])
      } else if (problem.status === 403) {
        // Verified but not a member of any team: explain, do not show the table.
        setNotAMember(true)
        setCustomers([])
      } else {
        setError(problem.message)
      }
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => {
    let active = true
    // Probe the session first; a 401 here is the normal signed-out case, not an
    // error, so it must not raise an alert. A 403 is a signed-in identity with no
    // team — the same refusal as the sign-in redirect, shown on the page.
    api
      .me()
      .then((who) => {
        if (!active) return
        setUser(who)
        setActiveTenant(who.activeTenant ?? null)
        setTenants(who.tenants ?? [])
        // A successful probe proves membership, so a stale ?login_error in the URL
        // must not keep showing the refusal.
        setNotAMember(false)
      })
      .catch((problem) => {
        if (!active) return
        if (problem.status === 403) setNotAMember(true)
        setUser(null)
      })
    refresh()
    return () => {
      active = false
    }
  }, [refresh])

  async function switchTenant(event) {
    const tenantId = Number(event.target.value)
    try {
      await api.switchTenant(tenantId)
      // Re-probe so the header, the list and the panel all follow the new tenant.
      const who = await api.me()
      setUser(who)
      setActiveTenant(who.activeTenant ?? null)
      setTenants(who.tenants ?? [])
      await refresh()
    } catch (problem) {
      setError(problem.message)
    }
  }

  async function signOut() {
    await api.signOut()
    setUser(null)
    setSignedOut(true)
    setNotAMember(false)
    setCustomers([])
  }

  async function save(values) {
    try {
      if (editing.id) await api.update(editing.id, values)
      else await api.create(values)
      setEditing(null)
      await refresh()
    } catch (problem) {
      // A 403 here is the server refusing a write for a non-member; surface the
      // message it sent rather than a silent no-op.
      if (problem.status === 403) setNotAMember(true)
      else setError(problem.message)
    }
  }

  async function remove(customer) {
    try {
      await api.remove(customer.id)
      await refresh()
    } catch (problem) {
      if (problem.status === 403) setNotAMember(true)
      else setError(problem.message)
    }
  }

  if (signedOut) {
    return (
      <main className="signin">
        <h1>Customers</h1>
        <p>Sign in to continue.</p>
        <a className="button" href={api.signInUrl()}>
          Sign in with Google
        </a>
      </main>
    )
  }

  if (notAMember) {
    return (
      <main className="signin">
        <h1>Customers</h1>
        <p role="alert">
          You&rsquo;re signed in, but you&rsquo;re not a member of any team yet. Ask an existing
          member to invite you.
        </p>
        {user && <p className="whoami">{user.email}</p>}
        <button onClick={signOut}>Sign out</button>
      </main>
    )
  }

  return (
    <main>
      <header className="bar">
        <h1>Customers</h1>
        <span className="whoami">
          {activeTenant && <span className="tenant-name">{activeTenant.name}</span>}
          {tenants.length > 1 && (
            <select
              aria-label="Active team"
              value={activeTenant?.id ?? ''}
              onChange={switchTenant}
            >
              {tenants.map((tenant) => (
                <option key={tenant.id} value={tenant.id}>
                  {tenant.name}
                </option>
              ))}
            </select>
          )}
          {user && (
            <>
              {user.email}
              <button onClick={signOut}>Sign out</button>
            </>
          )}
        </span>
      </header>

      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}

      <button onClick={() => setEditing({})}>New customer</button>

      {editing && (
        <CustomerForm
          initial={editing}
          onSubmit={save}
          onCancel={() => setEditing(null)}
        />
      )}

      {loading ? (
        <p>Loading…</p>
      ) : customers.length === 0 ? (
        <p>No customers yet.</p>
      ) : (
        <table>
          <thead>
            <tr>
              <th>Name</th>
              <th>Email</th>
              <th />
            </tr>
          </thead>
          <tbody>
            {customers.map((customer) => (
              <tr key={customer.id}>
                <td>{customer.name}</td>
                <td>{customer.email}</td>
                <td className="actions">
                  <button onClick={() => setEditing(customer)}>Edit</button>
                  <button onClick={() => remove(customer)}>Delete</button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      {activeTenant?.role === 'owner' && <TeamPanel tenant={activeTenant} me={user} />}
    </main>
  )
}
