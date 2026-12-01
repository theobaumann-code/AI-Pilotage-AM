// The boards' JSON saves (CSM, AM, step, checks) send the page's CSRF token. Signing in again in another tab renews the
// session's token, so a page left open sends a stale one: the server then answers 422 with X-CSRF-Expired, and the
// save is sent once more with a fresh token read from /csrf-token - the page's own token updated too, for Turbo's forms.
// Without a session any more (/csrf-token refused), the 422 stays, with the server's message.
function pageToken() {
  return document.querySelector("meta[name='csrf-token']")?.content
}

async function renewToken() {
  try {
    const response = await fetch("/csrf-token", { headers: { Accept: "application/json" }, credentials: "same-origin" })
    if (!response.ok) return false
    const { token } = await response.json()
    const meta = document.querySelector("meta[name='csrf-token']")
    if (!token || !meta) return false
    meta.content = token
    return true
  } catch {
    return false
  }
}

export async function csrfFetch(url, options = {}) {
  const send = () => fetch(url, { ...options, headers: { ...options.headers, "X-CSRF-Token": pageToken() } })
  const response = await send()
  if (response.status === 422 && response.headers.get("X-CSRF-Expired") && await renewToken()) return send()
  return response
}
