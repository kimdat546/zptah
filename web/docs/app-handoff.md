# App handoff: passkey steps of the iPhone app through a web sheet

The iPhone app cannot use the server's passkeys without the paid Apple program (Associated Domains). With this feature it
opens a page of the server in `ASWebAuthenticationSession`; the user confirms one named request there with the normal
passkey, and the app collects the result itself. Off by default: `APP_HANDOFF` must be `"on"`. While it is off every route
below answers the same 404 as an unknown path. The setting is checked by a middleware in front of the module, so before the
body size, `Origin`, rate limit, session and any database access.

## What needs it

| Step | Without the phone's passkey | In the app |
|---|---|---|
| Sign in | no way | web sheet |
| Connect the phone to a computer | yes: the computer asks "Confirm this device?" (Settings, Devices, Web app) | that way; no sheet |
| Choose projects and Monos, Control | yes: in the same dialog on the computer, or later on the device's row | that way, or the web sheet to add from the phone (needs Control) |
| Full access for a Mono | yes: on the computer | that way, or the web sheet (needs Control) |
| Reset a Mono's conversation | yes: on the computer | the web sheet, once turned on (`mono-reset`) |
| Delete a Mono | yes: on the computer | the web sheet, once turned on (`mono-delete`) and once the computer takes it (`monoDelete`) |
| Turn a Mono's browser on or raise it | yes: on the computer | the web sheet, once turned on (`mono-browser`) |
| Confirm a new device | yes: on the computer | the web sheet, once turned on (`device-confirm`). Denying one needs no passkey |
| Change the value or site of a vault entry, or delete it | yes: on the computer | the web sheet, once turned on (`vault`) |
| See or copy a vault value | yes: on the computer | the web sheet, once turned on (`vault-reveal`) |
| Terminal, revoking, passkeys, codes | on the computer or the web app | unchanged: the app says where |

No desktop change: the desktop sees an ordinary web device and spends the existing `selection_tickets`,
`mono_browser_tickets`, `mono_reset_tickets` and `device_approve_tickets`, with the checks it already has.

## Turning actions on

`APP_HANDOFF` alone gives what it gave before: sign-in, more projects and Monos, Full access. Everything else is named in
`APP_HANDOFF_ACTIONS`, a list separated by commas. It is empty by default, an unknown name does nothing, and there is no name
for "all". The list is read at every step, so taking a name off also ends its open requests. `GET /api/auth/app` tells the app
the names (`features`), so it offers only what this server takes.

| Name | Actions (`action` of a request) | Ticket |
|---|---|---|
| `mono-reset` | `mono-reset`; `mono-reset-files` also deletes the provider's session files | `mono_reset_tickets`, the Mono |
| `mono-delete` | `mono-delete`, for a desktop that advertises `monoDelete` | `mono_reset_tickets`, `delete:<Mono id>` |
| `mono-browser` | `mono-browser-on`, `-profile`, `-act`, `-full-auto`, `-unblock`, `-allow` (one more site on the list of allowed ones), `-any-site` (removes that list) | `mono_browser_tickets`, the Mono |
| `device-confirm` | `device-confirm`, with `targetDeviceId`; the page shows that device's name and key from the server's own rows | `device_approve_tickets`, the waiting device and `confirm` |
| `vault` | `vault-value`, `vault-site`, `vault-value-site`, `vault-remove`, with `entryId` | `mono_browser_tickets`, the word `vault` |
| `vault-reveal` | `vault-reveal`, with `entryId` | the same |

The action's name carries everything the page has to say, so the page takes its words from the server's row and never from the
link. The names of a Mono, a vault entry, a site and a browser profile are the
exception: the server does not know them (see Limits).

## Flow

`request`, `code`, `state` and `verifier` are 32 random bytes, base64url. The server stores SHA-256 of `request` and `code`.

1. The app makes `verifier` and `state`, keeps them in memory, and calls **start** with `challenge = S256(verifier)`,
   `client: "zptah-ios"` and, for an action, `{action, desktopId, deviceId, monoId?, targetDeviceId?, entryId?}`. Start of an action needs the app's
   session, an own live device with a confirmed Control grant on an own live computer (to confirm a device any confirmed grant,
   as in the web app, and an own device that still waits there). Answer: `request` (5 minutes).
2. The app opens `<server>/authorize#r=<request>&s=<state>` (plus `&n=<name>` for a Mono or a vault entry, and `&d=` for a site, or a browser profile with its trust level) in an ephemeral session.
   A fragment is never sent to a server or in a referrer. The web app reads and removes it before its router starts and keeps
   it in memory only. `/authorize` is a public route: it never leads to `/login` and never loads the account.
3. The page asks **describe** what the request is, and shows the app, the action and, for an action, the computer, the phone's
   name and fingerprint and the Mono's id. It answers only while the request is open; unknown, expired, approved and used
   requests get one and the same 404, so nobody learns which it was. Whoever started
   one can notice that it stopped being open early, but never who approved it.
4. "Continue with passkey": **options** stores a WebAuthn challenge in the request's row, and **approve** takes it out again
   before it verifies anything, so a failed attempt needs a new challenge. The assertion needs user verification, the counter
   rule and a user who is not blocked. No cookie is read or set: the page never has a session, and a signed-in browser is not
   enough. For an action the passkey must belong to the account that started it; credential ids are never listed. The code is
   stored in the batch of the counter update and only where none is set yet. Answer: `code` (60 seconds, and the row now
   expires with it).
5. The page replaces itself with the constant `zptah://app-handoff?code=…&state=…`. No request field can change the target.
   Cancel goes to the same address with `error=cancelled`.
6. The app takes the callback only from the session it opened, checks scheme, host and `state`, and calls **exchange** with
   `{client, request, code, verifier}`. The first call with the right code uses it up, whatever else is wrong with that call.
   One `DB.batch` uses the code and writes the result only if the code was just used and request, client, challenge, expiry,
   user and passkey are all still right, so recovery or a block cannot slip in between.
   - Sign-in (`action = 'sign-in'` only): a new `sessions` row, cookie in the answer. The session of the call's own cookie ends.
   - Action (never a sign-in code): needs the same live app session that started it; the computer and the Control grant are
     checked again in the same statement that writes the existing ticket kind.

## Routes

| Route | Auth |
|---|---|
| `GET /api/auth/app` → `{enabled: true, features}` | public |
| `POST /api/auth/app/start`, `/describe`, `/options`, `/approve`, `/exchange` | public, `Origin` and CSRF header like login |
| `POST /api/app/actions/start`, `/exchange` | session |

Public POSTs share 60 calls per IP per 10 minutes; starting an action, 20 per user per 10 minutes. An approval also counts
against the existing allowance of its ticket (10 Mono browser, 10 Mono reset and 20 device approval tickets per user per 10 minutes), so there are
no more of those than today; it counts after the passkey check, so a session alone cannot use them up. Ids travel in bodies, never in paths.

## Rules of the result

- The session is an ordinary one (7 days idle, 30 days at most, listed, revocable, ended by blocking). Its stored user agent
  is the constant `zptah iPhone app`, never the caller's text, so it cannot pose as a browser.
- It is **never fresh** (`reauth_at` stays null): it cannot mint tickets, approve a pairing, revoke or delete anything that
  needs a passkey today. This is stricter than a passkey login, which is fresh for 5 minutes.
- A ticket keeps its rules: 120 s (selection) or 60 s (Mono), single use, one user, computer, device and Mono, SHA-256 stored.
  The passkey check is at most 60 s old when it is minted, because the code lives 60 s.
- A Mono id `vault` or `delete:…` is refused: a ticket bound to it would mean something else to the desktop (the vault, or
  deleting a Mono).
- The activity log says which action a ticket was confirmed for (`handoff` in the ticket's row). Ids and names of actions only.
- Revoking any session (which is also how the web signs out everywhere else), recovery and blocking delete the account's
  approved sign-ins. A request also goes with the session that started it and with the passkey that approved it (`ON DELETE CASCADE`).

## Threats

| # | Threat | Answer |
|---|---|---|
| H1 | Another app claims `zptah://` and catches the callback | The code needs the verifier, which never leaves the app. Trying it burns it. `ASWebAuthenticationSession` returns the callback to the app that opened it |
| H2 | Someone sends a link of their own request ("sign me in") | The page names the app and the action and says to go on only if you just tapped it in the app. The code goes to the reader's device, not to the sender |
| H3 | A hostile app on the same phone starts its own request | Not preventable for a public client without Associated Domains, and iOS does not ask before an ephemeral sheet. Residual risk. The page says "an app on this phone that says it is zptah" and what a session can do. Such a session is never fresh and reads no chat until a computer confirms its device key, but it can list computers, devices, sessions and the activity log, make invites, rename devices and sign out others, like any session. It is listed and can be revoked |
| H4 | Stolen code, replay, guessing | 256 bits, 60 s, single use by one atomic update, bound to request, challenge, client, account and kind (sign-in or action) |
| H5 | Attacker's code pushed into the victim's app (login CSRF) | Callback only from the open session, `state`, and the verifier of that attempt. `onOpenURL` never handles it |
| H6 | Open redirect | The target is a constant in the page; there is no redirect parameter |
| H7 | Stolen app cookie | Can start an action request but not approve it; the ticket works only over the Noise link of that device key |
| H8 | Ticket used for something else | Bound in the row: user, computer, device, action, Mono, the starting session. See limits |
| H9 | Hijacked or signed-in browser approves alone | Every approval is a WebAuthn assertion with user verification for that row's challenge; cookies are not used |
| H10 | Leaks through logs, history, referrer | Secrets only in bodies, a fragment and the final callback; `no-store`, `Referrer-Policy: no-referrer`; error logs hold the route pattern only; audit holds ids and enums |
| H11 | Flooding | Limits above; expired rows are removed when a new request starts and by the daily cleanup |
| H12 | Framing, clickjacking | Existing CSP `frame-ancestors 'self'`, COOP |
| H13 | Rolling the Worker back | A version without the table ignores it and the app falls back when the routes are 404. A version with the page but without `APP_HANDOFF_ACTIONS` would take an open request for a further action as one for more projects, and give that ticket. So empty the list first and wait 6 minutes, until every open request is gone. Until then the app cannot tell, but the desktop refuses such a ticket for the action it was meant for |

## Limits

- **A vault ticket is for the vault, not for one entry or step.** The desktop asks the server about the word `vault` only. The page
  names the entry and the step chosen in the app, but a changed copy of the app could use the ticket once to see, change or delete
  another entry. The web app's own tickets have the same gap; closing it needs a desktop change. The page says so and
  every step in the vault is announced on the computer. **So `vault` alone does not keep a changed app from reading a value**: leaving
  out `vault-reveal` only takes the step out of the genuine app. Leave out both to rule it out.
- A revealed value goes from the desktop to the app inside the end-to-end encrypted link. The relay passes on sealed frames and
  stores none; no route of the Worker gets a value, and the audit rows hold the name of the action only. As everywhere on this
  link, the app takes the computer's key from the server the first time and pins it then.
- The desktop asks the server about a reset ticket without saying whether session files go too. The page says what was chosen
  in the app, but a changed copy of the app could use a ticket for "files are kept" to delete them. The page says that too.
- The desktop asks the server about a Mono ticket without saying what it is for, so a Full access ticket would also be
  accepted for raising that same Mono's browser settings, and one for a browser setting for another setting or Full access, and a selection ticket does not say which items are added. Both are
  as today; the app sends each only for the action shown. Closing it needs a desktop change.
- The desktop checks a Mono ticket against `monoId` when a call carries one, but `session.configure` acts on `conversationId`
  and nothing compares the two. A modified client with Control could so use a ticket for Mono A on Mono B. The gap is not new, but
  until now tickets came only from the server's own web app; with this feature a changed copy of the app can ask for one too,
  and the user still has to approve it. It needs a desktop fix (use only `conversationId` for `session.configure`), which is
  not part of this change; until then the page says so.
- Because of these two, the page states the widest effect: a selection approval can add any project or Mono, and a Mono
  approval can also cover its browser settings and, with a changed app, another Mono there.
- The server does not know the names of Monos, vault entries, sites and browser profiles. The page shows what the app put in the fragment,
  marked as the app's words, cut to 64 characters (a site: 256) without control and bidi characters, a Mono's beside its id.
- A compromised server can mint sessions and tickets, as today.

## Review

An independent review of this design (before any code) found no way to get a session or ticket and no blocker. Its 13 findings are
worked in above: one batch for the exchange, what ends open requests, the limits of H3, the split by kind, the Mono ticket
limit, the constant user agent, the check before everything else, challenge handling, silent describe, the shared ticket
allowance, replacing the old session, the page outside the router's state, and the widest effect in the page's words. A 4-digit
check number and a second flag were dropped as they added nothing.

A second independent review read the finished code. It found no way for a stranger, a web origin, a second account or a revoked
or recovery session to get a session or ticket. Settled from it: the page names the desktop gap above; Mono tickets are counted
after the passkey; a second link in the same tab is picked up; the page says "device", not "this phone", because it cannot know;
and tests now cover the conditions of the approving statement itself, racing approvals and the setting being off without the table.
