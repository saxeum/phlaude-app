import { useCallback, useEffect, useState } from 'react'
import * as api from './api.js'
import CustomerForm from './CustomerForm.jsx'

export default function App() {
  const [customers, setCustomers] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [editing, setEditing] = useState(null) // null | {} (new) | customer

  const refresh = useCallback(async () => {
    try {
      setCustomers(await api.list())
      setError('')
    } catch (problem) {
      setError(problem.message)
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => {
    refresh()
  }, [refresh])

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

  return (
    <main>
      <h1>Customers</h1>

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
