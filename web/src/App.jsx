import { useCallback, useEffect, useState } from 'react'
import * as api from './api.js'
import CustomerForm from './CustomerForm.jsx'

export default function App() {
  const [customers, setCustomers] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [editing, setEditing] = useState(null) // null | {} (new) | customer
  const [user, setUser] = useState(undefined) // undefined = probing, null = signed out
  const [signedOut, setSignedOut] = useState(false)

  const refresh = useCallback(async () => {
    try {
      setCustomers(await api.list())
      setError('')
      setSignedOut(false)
    } catch (problem) {
      // A 401 means the session ended (or never began): show sign-in, not an error.
      if (problem.status === 401) {
        setSignedOut(true)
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
    // error, so it must not raise an alert.
    api
      .me()
      .then((who) => active && setUser(who))
      .catch(() => active && setUser(null))
    refresh()
    return () => {
      active = false
    }
  }, [refresh])

  async function signOut() {
    await api.signOut()
    setUser(null)
    setSignedOut(true)
    setCustomers([])
  }

  async function save(values) {
    try {
      if (editing.id) await api.update(editing.id, values)
      else await api.create(values)
      setEditing(null)
      await refresh()
    } catch (problem) {
      setError(problem.message)
    }
  }

  async function remove(customer) {
    try {
      await api.remove(customer.id)
      await refresh()
    } catch (problem) {
      setError(problem.message)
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

  return (
    <main>
      <header className="bar">
        <h1>Customers</h1>
        {user && (
          <span className="whoami">
            {user.email}
            <button onClick={signOut}>Sign out</button>
          </span>
        )}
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
    </main>
  )
}
