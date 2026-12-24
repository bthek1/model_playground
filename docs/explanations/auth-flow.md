# JWT auth flow

Email and password sign-in, with two tokens from `djangorestframework-simplejwt`. The static site
(`VITE_BACKEND=off`) has no accounts, and none of this runs there.

| Token | Purpose | Lifetime (`SIMPLE_JWT` in `core/settings/base.py`) |
|---|---|---|
| Access | Authorises API requests | 60 minutes |
| Refresh | Gets a new access token | 7 days |

![Every request carries the access token. A 401 triggers one silent refresh and one retry.](../diagrams/auth-refresh.svg)

## Sign in

1. `useLogin()` (`src/hooks/useAuth.ts`) posts the email and password to `/api/token/`.
2. It stores `access_token` and `refresh_token` in `localStorage`.
3. It invalidates `queryKeys.auth.me`, so `useMe()` fetches `/api/accounts/me/` with the new token.

`useMe()` is disabled when there is no `access_token`, so a signed-out visitor sends no request.

## Requests and silent refresh

The Axios interceptors in `src/api/client.ts` do both jobs:

- **Request:** add `Authorization: Bearer <access_token>`.
- **Response with 401:** post the refresh token to `/api/token/refresh/`, store the new access token, and
  retry the request once. A `_retry` flag stops a loop.
- **Refresh fails:** remove both tokens and reject. The caller sees the 401.

`ROTATE_REFRESH_TOKENS` is on, so the refresh response also carries a new refresh token. The client does
not store it. The first refresh token stays valid because rotation does not blacklist it, so a session
ends 7 days after sign-in whatever the activity.

## Sign out

`useLogout()` removes both tokens and clears the query cache. The server does not revoke tokens. That
needs the simplejwt blacklist app, which is not installed.

## Route access

There are no protected routes. Every page is public, and the API enforces access: DRF's default
permission is `IsAuthenticated`, and public views opt out. The landing page `/` sends a signed-in user to
`/home`.

## Token storage

`localStorage` survives a refresh without a server round trip, but any script on the page can read it.
A strict Content Security Policy reduces that risk. `httpOnly` cookies would remove it, and need backend
changes.
