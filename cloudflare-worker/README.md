# Wortschatz – Cloud backup backend (Cloudflare Worker + D1)

Optional backend for the [Wortschatz iOS app](../README.md). It stores each user's learning progress
and downloaded verb conjugations so they survive reinstalling the app or moving to a new iPhone.

**Self-hosted by design:** every user deploys their own Worker in their own Cloudflare account.
The app ships without any server address or credentials; both are entered in the app's
**Einstellungen** (Settings) tab. Without a backend the app works fully offline.

| File | Purpose |
|---|---|
| `worker.js` | Worker code (`/v1/health` and `/v1/progress` endpoints). |
| `schema.sql` | D1 database tables. |
| `wrangler.toml` | Example configuration with `<...>` placeholders. |
| `.dev.vars.example` | Example secret for local development. |
| `API.md` | API contract: authentication, endpoints, limits, errors. |

## Requirements

- A Cloudflare account (the free Workers and D1 plans are enough for personal use).
- [Node.js](https://nodejs.org) 18 or later, to run `npx wrangler`.
- Log in once: `npx wrangler login`.

## What gets created in Cloudflare

| Resource | Binding | Purpose |
|---|---|---|
| D1 database | `DB` | Stores progress (tables from `schema.sql`). |
| Rate limiter | `RL` | Limit per device key (~30/min). |
| Rate limiter | `RL_IP` | Limit per IP address (~120/min). |
| Secret | `APP_TOKEN` | Token the app sends in the `X-App-Token` header. |

The binding names (`DB`, `RL`, `RL_IP`, `APP_TOKEN`) must match exactly; the code uses them as-is.

## Setup

### 1. Create the D1 database

```sh
npx wrangler d1 create wortschatz-progress
```

Copy the returned `database_id` into `wrangler.toml` in place of `<YOUR_DATABASE_ID>`.

### 2. Apply the schema

```sh
npx wrangler d1 execute wortschatz-progress --remote --file=schema.sql
```

Check that the `users`, `progress` and `conjugations` tables exist:

```sh
npx wrangler d1 execute wortschatz-progress --remote --command "SELECT name FROM sqlite_master WHERE type='table'"
```

### 3. Configure the rate limiters

In `wrangler.toml`, replace `<YOUR_NAMESPACE_ID_1>` and `<YOUR_NAMESPACE_ID_2>` with two different positive
integers (for example `"1001"` and `"1002"`). They only need to be unique within your account; nothing has to be
created beforehand. `period` can only be `10` or `60` seconds.

### 4. Deploy the Worker

```sh
npx wrangler deploy
```

Wrangler prints the Worker URL, in the form `https://wortschatz-progress.<your-subdomain>.workers.dev`.

### 5. Create the `APP_TOKEN` secret

Generate a long random token, for example:

```sh
openssl rand -base64 32 | tr '+/' '-_' | tr -d '='
```

Store it as a Worker secret (Wrangler prompts for it; it never ends up in a file):

```sh
npx wrangler secret put APP_TOKEN
```

You can also do this in the dashboard: Workers & Pages → `wortschatz-progress` → Settings → Variables and Secrets →
Add → type *Secret*.

Keep the token in a password manager; you will need it in the app. **Never commit it.** If the secret is missing, the
Worker answers `500 server_misconfigured` to every request (it fails closed).

### 6. Custom domain (optional)

If you have a domain managed by Cloudflare, uncomment `routes` in `wrangler.toml` with your domain and run
`npx wrangler deploy` again (or use the dashboard: Worker → Settings → Domains & Routes → Add → Custom domain).
Otherwise use the `*.workers.dev` URL.

### 7. Test

```sh
curl -H "X-App-Token: <YOUR_TOKEN>" \
     -H "User-Agent: Wortschatz/1.0" \
     https://wortschatz-progress.<your-subdomain>.workers.dev/v1/health
```

Expected response: `{"ok":true}`.

- **Every** route, including `/v1/health`, requires the `X-App-Token` header. Without it: `401 unauthorized`.
- Always send a normal `User-Agent`. Some clients without one (or with a generic scripting one) get
  `error code: 1010` from Cloudflare, which does not come from the Worker.

### 8. Configure the app

In the app, open the **Einstellungen** tab and fill in:

- **Server address:** the URL from step 4 (or your custom domain), without a trailing `/`.
- **App token:** the `APP_TOKEN` value from step 5.

Then choose **Geräteschlüssel & Sicherung → Sicherung einrichten**. The app generates its own device key
(`Authorization: Bearer …`), and the first upload creates the user in the database. The Worker only stores a SHA-256
hash of that key. See [`API.md`](API.md) for details.

## Local development (optional)

```sh
cp .dev.vars.example .dev.vars          # put a test token in it
npx wrangler d1 execute wortschatz-progress --local --file=schema.sql
npx wrangler dev
```

## Maintenance

- **Rotate the token:** `npx wrangler secret put APP_TOKEN` with the new value, then update it in Einstellungen.
- **Delete a device's data:** the app has a "Fortschritt in der Cloud löschen" button (`DELETE /v1/progress`).
- **View logs:** `npx wrangler tail`.
