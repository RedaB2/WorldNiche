// The launcher hands this tab a one-use ticket in the fragment. Remove it
// before doing any I/O. Never store credentials in cookies or web storage.
let ticket = location.hash.slice(1)
if (ticket) history.replaceState(null, '', '/')
let token
export async function readEvents() {
  if (ticket) {
    const response = await fetch('/api/open', {
      method: 'POST', headers: {Authorization: 'Bearer ' + ticket},
      redirect: 'error', cache: 'no-store', credentials: 'omit'
    })
    ticket = undefined
    if (!response.ok) return response
    token = (await response.json()).token
  }
  return fetch('/api/events', {
    headers: token ? {Authorization: 'Bearer ' + token} : {},
    redirect: 'error', cache: 'no-store', credentials: 'omit'
  })
}
