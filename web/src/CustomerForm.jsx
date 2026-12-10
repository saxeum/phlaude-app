import { useState } from 'react'

// Same bounds as customers.yaml, so the common mistake is a field message and
// not a 400 round trip. The API still validates; this is not the enforcement.
export const NAME_MAX = 100
export const EMAIL_MAX = 320
const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/

export function validate({ name, email }) {
  const errors = {}

  if (!name.trim()) errors.name = 'Name is required'
  else if (name.length > NAME_MAX) errors.name = `Name is at most ${NAME_MAX} characters`

  if (!email.trim()) errors.email = 'Email is required'
  else if (email.length > EMAIL_MAX) errors.email = `Email is at most ${EMAIL_MAX} characters`
  else if (!EMAIL.test(email)) errors.email = 'Email is not valid'

  return errors
}

export default function CustomerForm({ initial = {}, onSubmit, onCancel }) {
  const [name, setName] = useState(initial.name ?? '')
  const [email, setEmail] = useState(initial.email ?? '')
  const [errors, setErrors] = useState({})
  const [busy, setBusy] = useState(false)

  async function submit(event) {
    event.preventDefault()

    const found = validate({ name, email })
    setErrors(found)
    if (Object.keys(found).length > 0) return

    setBusy(true)
    try {
      await onSubmit({ name: name.trim(), email: email.trim() })
    } finally {
      setBusy(false)
    }
  }

  return (
    <form className="form" onSubmit={submit} noValidate>
      <label>
        Name
        <input value={name} onChange={(event) => setName(event.target.value)} />
      </label>
      {errors.name && <p className="error">{errors.name}</p>}

      <label>
        Email
        <input value={email} onChange={(event) => setEmail(event.target.value)} />
      </label>
      {errors.email && <p className="error">{errors.email}</p>}

      <div className="actions">
        <button type="submit" disabled={busy}>
          {initial.id ? 'Save' : 'Create'}
        </button>
        <button type="button" disabled={busy} onClick={onCancel}>
          Cancel
        </button>
      </div>
    </form>
  )
}
