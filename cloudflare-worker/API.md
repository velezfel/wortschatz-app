# Wortschatz – Progress backup API

- **Base URL:** your Worker's URL, e.g. `https://wortschatz-progress.<YOUR_SUBDOMAIN>.workers.dev`, or your custom domain (see [`README.md`](README.md)).
- **Worker:** `wortschatz-progress` (code: `worker.js`)
- **D1 database:** `wortschatz-progress` (schema: `schema.sql`)
- The app holds **no** Cloudflare credentials. It uses two credentials: the app token and the device key.

## App token (`X-App-Token`)

- **Every** request, including `/v1/health`, must send `X-App-Token: <token>`. The value is the Worker's `APP_TOKEN` secret.
- In the app it is entered in the **Einstellungen** tab and stored in the Keychain. Never commit or log it.
- Missing or wrong token: `401 {"error":{"code":"unauthorized","message":"missing or invalid app token"}}`. It is checked in constant time and **before** the rate limiter and the database.
- If the secret is not configured on the Worker, it answers `500 server_misconfigured` (fails closed).

## Authentication: device key

- The app generates 32 random bytes once (`SecRandomCopyBytes`) and encodes them as **base64url without `=`** (43 characters, alphabet `A-Z a-z 0-9 - _`). Keys of 43–128 characters are accepted.
- Sent on every request: `Authorization: Bearer <key>`.
- The Worker only stores `SHA-256("wortschatz-v1:" + key)`. There is no sign-up: the first `PUT` creates the user.
- The app keeps the key in the Keychain with `kSecAttrSynchronizable = true` and `kSecAttrAccessibleAfterFirstUnlock`, so it syncs through iCloud Keychain and **survives deleting the app**. It is also shown in the app as a *Wiederherstellungsschlüssel* (recovery key) to copy and paste by hand.
- Whoever has the key can read and overwrite the progress: never log it.

## Endpoints

All timestamps are **integer milliseconds since 1970 (UTC)**. `key` = `Word.key` (`"lemma|article"`). `status` ∈ `neu | lernend | gemeistert`.

### `GET /v1/health`
`200 {"ok":true}` — requires `X-App-Token` (not the device key).

### `GET /v1/progress?since=<ms>`
Returns what the **server** received after `since` (use the `serverTime` of the last sync; `0` = everything).

```json
{
  "serverTime": 1797363168166,
  "progress": [
    {"key":"Haus|das","correctCount":3,"wrongCount":1,"streak":2,"status":"lernend","lastSeen":1797363167005,"updatedAt":1797363167005}
  ],
  "conjugations": [
    {"key":"gehen|","entries":[{"label":"ich (Präsens)","value":"gehe"}],"updatedAt":1797363167005}
  ]
}
```
`lastSeen` may be `null`. `entries` has the same shape as the app's `[ConjugationEntry]` (`label`, `value`).

### `PUT /v1/progress`
Body (both arrays optional):
```json
{
  "progress": [ {"key":"…","correctCount":0,"wrongCount":0,"streak":0,"status":"neu","lastSeen":null,"updatedAt":1797363167005} ],
  "conjugations": [ {"key":"…","entries":[{"label":"…","value":"…"}],"updatedAt":1797363167005} ]
}
```
Response `200`:
```json
{"serverTime":1797363190370,"progressApplied":1000,"conjugationsApplied":0,"received":{"progress":1000,"conjugations":0}}
```
- **Last write wins per word:** a row is only applied if its `updatedAt` is newer than the stored one. Sending stale data is harmless (`progressApplied` counts it as not applied).
- `Content-Type: application/json`.

### `DELETE /v1/progress`
Deletes everything stored for this key. `200 {"deleted":true}`.

## Limits and errors

- Body ≤ 1,000,000 bytes; ≤ 1000 items (progress + conjugations) per `PUT` → the app sends batches of 500.
- Conjugation: ≤ 200 entries and ≤ 16 KB per verb. `key` ≤ 200 characters. Integers ≥ 0. `updatedAt`/`lastSeen` at most 24 h in the future.
- Approximate rate: 30 requests/min per key, 120/min per IP → `429`. Retry later with backoff.
- Errors: `{"error":{"code":"…","message":"…"}}` with `400` (`bad_json`, `bad_progress`, `bad_conjugation`, `bad_since`), `401 unauthorized` (app token or device key), `404 not_found`, `405 method_not_allowed`, `413 too_large | too_many_items`, `429 rate_limited`, `500 server_error | server_misconfigured`.
- Send your own `User-Agent` (e.g. `Wortschatz/1.0`). Clients without a browser/app User-Agent may get `error code: 1010` from Cloudflare.

## How the app syncs (`SyncService`)

1. **Timestamps:** each `Word` has `progressUpdatedAt` and `conjugationUpdatedAt`, set when an answer is recorded or a conjugation is downloaded. `lastServerSync` (the server's `serverTime`) and `lastPushedAt` are kept in `UserDefaults`.
2. **One sync:** `GET ?since=lastServerSync` → apply remote rows that are newer than local → `PUT` local changes newer than `lastPushedAt` in batches of 500 (advancing `lastPushedAt` after each `200`) → save `lastServerSync`.
3. **When:** on launch (after the CSV import), when the app becomes active, when it goes to the background (with a background task), ~30 s after the last answer (debounced), and when the network comes back with pending changes. Never blocks the UI.
4. **Offline:** everything stays local; network failures are ignored and retried on the next trigger. Errors are only shown in the backup screen.
5. **New iPhone / reinstall:** if the Keychain has the key, the first sync restores everything. Otherwise the user can paste the recovery key; then the server wins for every word it knows, and only words it doesn't know are uploaded.
