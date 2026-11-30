# Blog API

API-only Rails 8.1 app (Ruby 4.0) serving a JSON blog API under `/api/v1`:
users, JWT access tokens with rotating refresh tokens, email verification and
password reset by email, articles written in Markdown, likes, private
bookmarks ("saved articles"), and nested comments.

The database is **PostgreSQL 17, running in Docker** (see `docker-compose.yml`).
Only the database runs in a container; Rails runs directly on your machine.

## Requirements

- Ruby 4.0 (see `.ruby-version`)
- Docker Desktop

You do **not** need PostgreSQL installed locally. The `pg` gem ships with its own
client library.

## Setup

Commands below are for Windows PowerShell. On macOS/Linux use `bin/rails ...`
instead of `ruby bin\rails ...`.

1. **Start Docker Desktop** and wait until it reports that the engine is running.

2. **Start the database** from the project root:

   ```powershell
   docker compose up -d
   ```

   This starts the `db` service (`postgres:17`) on `localhost:5432` with user
   `postgres` / password `postgres`. Data is kept in the `postgres_data` named
   volume, so it survives restarts. Check it with `docker compose ps`; the
   status should read `healthy`.

3. **Install gems and set up the database:**

   ```powershell
   bundle install
   ruby bin\rails db:create
   ruby bin\rails db:migrate
   ruby bin\rails db:seed
   ```

   `db:seed` is idempotent (safe to run again) and prints the demo accounts at
   the end. All of them use the password `password123`:

   | Email               | Username | Password      |
   | ------------------- | -------- | ------------- |
   | `alice@example.com` | `alice`  | `password123` |
   | `bob@example.com`   | `bob`    | `password123` |
   | `carol@example.com` | `carol`  | `password123` |

4. **Run the server:**

   ```powershell
   ruby bin\rails server
   ```

   The API is then at `http://localhost:3000/api/v1`. Uploaded files are stored
   in `storage/` (git-ignored) in development.

   Image variants are generated with **libvips**, which must be installed
   (Windows with RubyInstaller:
   `ridk exec pacman -S mingw-w64-ucrt-x86_64-libvips`; the production Docker
   image installs `libvips`). On Windows libvips may print
   `VIPS-WARNING ... unable to load vips-heif.dll` and similar on startup:
   those are optional format modules and can be ignored.

## Running the tests

```powershell
ruby bin\rails test
```

Tests use a separate `blog_test` database in the same container, so
`docker compose up -d` must be running first.

After pulling new migrations, run `ruby bin\rails db:migrate` and then
`ruby bin\rails db:test:prepare` before the tests. On Windows Rails cannot
refresh the test database by itself (it shells out to `bin/rails`), so it
reports "Migrations are pending" instead.

Uploaded test files go to `tmp/storage` and are deleted after the run. Fixture
images live in `test/fixtures/files`.

`test/integration/list_query_counts_test.rb` checks that list endpoints have
no N+1 queries: a page of 20 records must take exactly as many SQL queries as
a page of 2.

To count queries by hand in development, create 20 demo articles. Each one has
a cover image, an author with an avatar, and a title starting with
`[N+1 demo]`. Then read the SQL lines of one request in `log/development.log`.

```powershell
ruby bin\rails demo_articles:create   # idempotent; users nplus1_demo_1..4, password password123
ruby bin\rails demo_articles:remove   # deletes only those users, their articles and images
```

## Working with the database

Open a `psql` shell inside the container:

```powershell
docker compose exec db psql -U postgres blog_development
```

Useful commands:

```powershell
docker compose ps          # is the database running?
docker compose logs db     # database logs
docker compose stop        # stop the database (data is kept)
docker compose down -v     # remove the container AND delete all data
ruby bin\rails db:reset    # drop, recreate, load schema and seed
```

### Connection settings

In development and test, `config/database.yml` reads these environment
variables:

| Variable            | Default     |
| ------------------- | ----------- |
| `DATABASE_HOST`     | `localhost` |
| `DATABASE_PORT`     | `5432`      |
| `DATABASE_USERNAME` | `postgres`  |
| `DATABASE_PASSWORD` | `postgres`  |

The defaults match `docker-compose.yml`, so you don't need to set anything
locally.

**Production** uses `DATABASE_URL` only, for example a Neon connection string:

```
DATABASE_URL=postgres://USER:PASSWORD@HOST/DBNAME?sslmode=require
```

Use Neon's **direct** connection string, not the pooled one (see
[Deploying to Render](#deploying-to-render)).

`db/seeds.rb` refuses to run in production, because it creates accounts with
known passwords.

## Authentication

Two tokens work together:

|                    | Access token                                   | Refresh token                                                  |
| ------------------ | ---------------------------------------------- | -------------------------------------------------------------- |
| Format             | JWT, HS256                                     | Random opaque string                                           |
| Lifetime           | 15 minutes (`expires_in: 900`)                 | 30 days, **single use**                                        |
| Travels as         | `Authorization: Bearer <access_token>`         | httpOnly cookie `refresh_token`, sent only to `/api/v1/auth/*` |
| Stored by the API  | Nothing (claims are checked against the user)  | Only a SHA-256 digest, in `refresh_tokens`                     |
| Kept by the client | **In memory only** (not `localStorage`)        | The browser's cookie jar; JavaScript cannot read it            |

### The flow

1. **Log in or sign up.** The response body is a session response,
   `{ "access_token": "...", "expires_in": 900, "user": { ... } }`, and the
   response sets the refresh cookie.
2. **Call the API** with `Authorization: Bearer <access_token>`.
3. **When the access token expires** (a 401, or shortly before `expires_in`
   runs out), call `POST /auth/refresh` with no body. The browser sends the
   cookie; the response is a new session response and replaces the cookie
   with a new one. A page reload starts the same way: the access token was
   only in memory, so call refresh to restore the session (the response
   includes `user`). A 401 from refresh means the session is over: log in again.
4. **Log out** with `DELETE /auth/logout`. It ends this session and clears the
   cookie. `DELETE /auth/sessions` (with the access token) ends every session
   of the user.

### Access tokens

Claims: `sub` (user id, as a string), `iss` (`blog-api`), `aud` (`blog-ui`),
`iat`, `exp`, `jti` (unique id), `ver` (the user's token version) and `sid`
(the session). Verification accepts only HS256 (`none`, RS256 and any other
algorithm are rejected), checks the signature, `exp`, `iss`, `aud` and that
every claim is present. Then it checks in the database that:

- the user still exists;
- `ver` equals `users.token_version`. A password change or "log out
  everywhere" increments it, so **all** of the user's access tokens fail at once;
- the session `sid` is still active, so logging out kills that session's access
  tokens immediately rather than after 15 minutes.

Any failure is a 401 with `WWW-Authenticate: Bearer`.

### Refresh tokens and rotation

Each login, signup or password change starts a **session** (a token family).
Every refresh revokes the refresh token it used and issues a new one in the
same session, so each refresh token works exactly once.

**Reuse detection:** if a refresh token that was already used comes back,
someone has a copy of it. The API cannot tell the thief from the real user,
so it **revokes the whole session**: the refresh returns 401, and both the
newest refresh token and the session's access tokens stop working. The
user's other sessions (other devices) are not affected.

The consequence for clients: **never send two refresh requests at the same
time**, for example from two browser tabs. The second one presents a token
the first has just used, which counts as reuse and ends the session. Run at
most one refresh at a time and share its result.

### The cookie, CSRF and the Origin check

The refresh cookie is `HttpOnly`, `SameSite=Strict`, `Secure` in production,
`Path=/api/v1/auth`, and expires after 30 days. Because of the path, the
browser does not send it with ordinary API requests, only to refresh and
logout.

Signup, login, refresh and logout also require an **allowed `Origin`
header**, as a second defence against cross-site requests (and against a
hostile page logging you into someone else's account). Requests without an
Origin, or from any other origin, get
`403 { "errors": { "base": [ "Request origin not allowed" ] } }`. Browsers
always send Origin on POST and DELETE; curl and Postman must set it.

- Allowed origins are the **frontend's** origin, not the API's: in
  development the browser talks to Vite on `http://localhost:5173`, which
  proxies to Rails. Development and test allow `http://localhost:5173`.
- Production reads them from **`APP_ORIGIN`** (comma-separated, e.g.
  `https://blog.example.com`).

The frontend and the API must share one origin (the Vite proxy in
development, the Cloudflare Worker in production): the API has no CORS
setup, and a `SameSite=Strict` cookie is not sent across sites.

### curl examples (PowerShell)

The cookie jar file holds a live refresh token, so keep it out of the
project folder and delete it afterwards. `-c` saves cookies from the
response, `-b` sends them.

```powershell
$API = "http://localhost:3000/api/v1"
$ORIGIN = "http://localhost:5173"
$JAR = "$env:TEMP\blog-cookies.txt"

# Log in: the access token is in the body, the refresh token goes into the jar.
$session = curl.exe -s -c $JAR -X POST "$API/login" -H "Origin: $ORIGIN" `
  -H "Content-Type: application/json" `
  -d '{\"email\":\"alice@example.com\",\"password\":\"password123\"}' | ConvertFrom-Json
$TOKEN = $session.access_token

# Use the access token.
curl.exe -s "$API/me" -H "Authorization: Bearer $TOKEN"

# Refresh: send the cookie (-b) and save the rotated one (-c).
$TOKEN = (curl.exe -s -b $JAR -c $JAR -X POST "$API/auth/refresh" -H "Origin: $ORIGIN" | ConvertFrom-Json).access_token

# Log out: ends this session and clears the cookie (204).
curl.exe -s -o NUL -w "%{http_code}`n" -b $JAR -c $JAR -X DELETE "$API/auth/logout" -H "Origin: $ORIGIN"
curl.exe -s -o NUL -w "%{http_code}`n" "$API/me" -H "Authorization: Bearer $TOKEN"   # 401 now

Remove-Item $JAR
```

Reuse detection in action: save a copy of the jar, refresh, then replay the
copy.

```powershell
$session = curl.exe -s -c $JAR -X POST "$API/login" -H "Origin: $ORIGIN" `
  -H "Content-Type: application/json" `
  -d '{\"email\":\"alice@example.com\",\"password\":\"password123\"}' | ConvertFrom-Json
Copy-Item $JAR "$JAR.stolen"
curl.exe -s -o NUL -w "%{http_code}`n" -b $JAR -c $JAR -X POST "$API/auth/refresh" -H "Origin: $ORIGIN"  # 200
curl.exe -s -o NUL -w "%{http_code}`n" -b "$JAR.stolen" -X POST "$API/auth/refresh" -H "Origin: $ORIGIN"  # 401: reuse
curl.exe -s -o NUL -w "%{http_code}`n" -b $JAR -X POST "$API/auth/refresh" -H "Origin: $ORIGIN"  # 401: session revoked
Remove-Item $JAR, "$JAR.stolen"
```

Log out everywhere uses the access token, not the cookie:

```powershell
curl.exe -s -o NUL -w "%{http_code}`n" -X DELETE "$API/auth/sessions" -H "Authorization: Bearer $TOKEN"
```

### Configuration and production

Settings live in `config/initializers/auth.rb` (`config.x.auth`).

- **Signing secret:** `jwt.access_token_secret` in the encrypted credentials
  (`config/credentials.yml.enc`, decrypted with `config/master.key` or
  `RAILS_MASTER_KEY`). To set or rotate it:
  `$env:EDITOR="code --wait"; ruby bin\rails credentials:edit`, then
  ```yaml
  jwt:
    access_token_secret: <output of: ruby -rsecurerandom -e "puts SecureRandom.hex(64)">
  ```
  Rotating it invalidates every access token; refresh tokens keep working, so
  clients recover with one refresh. Tests derive their own key from
  `secret_key_base` and do not need the master key.
- **Production refuses to boot** without the secret (that is, without
  `RAILS_MASTER_KEY`) or without `APP_ORIGIN`.
- **`config.assume_ssl = true`** in production: TLS ends at the Cloudflare
  Worker, and without it Rails sees plain HTTP and silently refuses to set
  the `Secure` cookie.
- The Worker must pass the `Cookie` and `Origin` request headers and the
  `Set-Cookie` response header through unchanged.

## Email verification and password reset

Both work with a link that Rails emails to the user. Links point to the
**frontend** (`APP_URL`), never to this API; the frontend page reads the
token from the URL **fragment** (`#token=...`) and posts it to the API:

| Email                | Link                                  | The page then calls          | Token valid for |
| -------------------- | ------------------------------------- | ---------------------------- | --------------- |
| Verify your email    | `APP_URL/verify-email#token=...`      | `POST /email/verify`         | 24 hours        |
| Reset your password  | `APP_URL/reset-password#token=...`    | `POST /password/reset`       | 15 minutes      |

The token is in the fragment, not the query string, because browsers never
send the fragment to a server: opening the link doesn't put the token in the
Cloudflare Worker's or Rails' request logs, and it isn't in `Referer`
headers. It reaches Rails only in the JSON body of the POST, where the
`token` param is filtered from the log. The value is form-encoded
(`URI.encode_www_form`), so read it with `URLSearchParams` on the raw
`location.hash`.

Tokens are signed (Rails `generates_token_for`), so nothing is stored for
them. Each works **once**: the verification token is tied to the email
address and to "not verified yet", the reset token to the current password
(its salt) and the email address. Changing either makes older tokens invalid.
Signed is not encrypted, and the tokens appear in URLs, so a token contains
only the user id and an HMAC of those values, never the email or the salt.
An invalid, expired or used token is a 422 `{"errors":{"token":["is invalid or has expired"]}}`.

### Email verification

- **Signup** sends the verification email. The new user's `email_verified_at`
  is `null` (see `GET /me`).
- **Until the email is verified**, the user can log in, read, like, bookmark
  and edit their profile, but **can't create articles or comments**
  (replies included). Those return 403:
  `{"errors":{"email_verification":["Verify your email address to create articles and comments"]}}`.
  Editing or deleting content they already have keeps working.
- **`POST /email/verify`** `{ "token": "..." }` → 204. No login needed (the
  link may be opened in another browser); the user's sessions are not
  touched, and the current access token can create right away.
- **`POST /me/email_verification`** (Bearer, no body) sends the email again →
  202 `{ "message": "..." }`; 422 `{"errors":{"email":["is already verified"]}}`
  when there's nothing to verify.
- **Changing the email** with `PATCH /me` makes the account unverified again
  and sends a verification email to the new address. Older verification
  links (to the old address) stop working.
- Users who existed before email verification count as verified.

### Password reset

- **`POST /password/forgot`** `{ "email": "..." }` → always **202**
  `{ "message": "If an account exists for that email, ..." }`. The answer is
  the same whether or not the account exists, so it can't be used to find
  out who has an account; the email is only sent when it does. A missing
  `email` is a 400.
- **`POST /password/reset`** `{ "token": "...", "password": "...", "password_confirmation": "..." }`
  → **204**. It sets the password and **signs the user out everywhere** (every
  access and refresh token stops working, like `PATCH /me/password`); the
  user then logs in with the new password. It also marks the email as
  verified, since the user just proved they can read it. 422 `token` for a
  bad token, 422 `password` / `password_confirmation` for an invalid
  password (the token stays usable then).
- None of these need a login, the cookie or an `Origin` header.

### Rate limits

Over a limit the API answers **429**
`{"errors":{"base":["Too many requests: try again later"]}}` with a
`Retry-After` header (seconds; the whole window, an upper bound).

| Endpoint                    | Limit                                                        |
| --------------------------- | ------------------------------------------------------------ |
| `POST /password/forgot`     | 3 per hour per email address (counted whether or not the account exists), 20 per 15 minutes per IP |
| `POST /password/reset`      | 10 per 15 minutes per IP                                     |
| `POST /me/email_verification` | 3 per hour per user, 20 per 15 minutes per IP              |

- The counters live in `Rails.cache`, which in production is the file store
  in `tmp/cache` on the container's disk. Every deploy and every spin-down of
  the free plan resets them, and they aren't shared between instances (there
  is one). Tests use their own memory store (`config.x.rate_limit_store`,
  `config/initializers/rate_limits.rb`).
- **Client IPs:** in production every request reaches Rails through the
  Cloudflare Worker, which doesn't forward the browser's IP, so
  `request.remote_ip` is shared by many (possibly all) users. The per-IP
  limits are therefore only a generous backstop that applies to everyone
  together; the per-email and per-user limits are the real protection.
  Per-IP limits that mean something need the Worker to forward the client
  IP in a header Rails can trust.

## Email delivery

Emails (`UserMailer`: verification and password reset, text + HTML) are sent
with `deliver_later`, so the request doesn't wait for the email provider. The
job carries only the user's id; the token is generated when the email is
built, so it never appears in the job's logged arguments. Request params
named `token` and `password` are filtered from the log. Action Mailer logs
the **whole email (links included) at debug level**, which development uses;
production logs at `info` (only "Delivered mail ..."), so don't run it at
`RAILS_LOG_LEVEL=debug`.

| Variable               | Development / test default      | Production                                    |
| ---------------------- | ------------------------------- | --------------------------------------------- |
| `APP_URL`              | `http://localhost:5173`         | **Required**. The frontend's URL, e.g. `https://blog.example.com` (no path) |
| `MAIL_FROM`            | `Blog <no-reply@localhost>`     | **Required**. An address of a domain verified with the provider, as `Name <address>` or just `address` (checked at boot) |
| `MAIL_DELIVERY_METHOD` | (letter_opener / test)          | **Required**. The provider's Action Mailer delivery method |

Settings: `config/initializers/mail.rb` (`config.x.mail`). Production
**refuses to boot** when one of these is missing, `APP_URL` isn't an http(s)
URL without a path, or no gem has registered `MAIL_DELIVERY_METHOD`
(`lib/mail_settings.rb`).

- **Development:** [letter_opener](https://github.com/ryanb/letter_opener)
  opens every email in the browser (copies in `tmp/letter_opener`), which is
  also where you get the links and tokens when testing by hand. Previews of
  every email: <http://localhost:3000/rails/mailers> (`test/mailers/previews`,
  using the first user in the database).
- **Test:** the `:test` delivery method; jobs are only enqueued
  (`assert_enqueued_email_with`).
- **Production:** Render's free plan **blocks outgoing SMTP ports**, so email
  goes through a provider's **HTTP API**: **Brevo**, via
  `lib/brevo_delivery.rb`, a small delivery method that POSTs each email to
  `https://api.brevo.com/v3/smtp/email` (Brevo has no maintained Action Mailer
  gem). `config/initializers/brevo.rb` registers it as `:brevo`. A rejected
  email (non-2xx) raises `BrevoDelivery::Error` with Brevo's message, so it
  shows up in the log. To set it up:
  1. In Brevo, create an **API key** (Settings → SMTP & API → API Keys; the
     API key, not the SMTP key).
  2. Add the sender in Brevo (Senders, Domains & Dedicated IPs). Best:
     **authenticate a domain you own** (the DKIM/DMARC DNS records Brevo
     shows) and send from an address on it. Without your own domain, Brevo
     can verify a single sender address, but mail "from" a free address
     (Gmail, Yahoo...) sent through Brevo often fails DMARC and lands in spam
     or is rejected.
  3. On Render set `MAIL_DELIVERY_METHOD=brevo`, `BREVO_API_KEY`, `MAIL_FROM`
     (that sender, e.g. `Blog <no-reply@yourdomain.com>`) and `APP_URL`
     **before** deploying: production refuses to boot without them.

  Another provider: a gem (or a class like `BrevoDelivery`) that registers its
  delivery method, its ENV variables in `MailSettings::PROVIDER_ENV`, and its
  name as `MAIL_DELIVERY_METHOD`.
- **Real emails from development:** start Rails with
  `$env:MAIL_DELIVERY_METHOD="brevo"; $env:BREVO_API_KEY="..."; $env:MAIL_FROM="Blog <you@yourdomain.com>"`
  set in that PowerShell window (never in a committed file), then sign up with
  your own address. Delivery errors are raised in that mode (check the Rails
  log), and the links still point to `APP_URL` (`http://localhost:5173`).

**Jobs run in-process (`:async`).** Production uses Active Job's `:async`
adapter: jobs run in a thread pool inside the Puma process, after the
response. There is no Solid Queue on purpose: its workers poll the database
every few seconds, which would keep Neon's compute from ever suspending. The
trade-offs:
- A job that hasn't run yet is **lost** when the process stops (deploy,
  crash, the free plan's spin-down). An email is normally sent within
  seconds, so this only hits emails requested right before a restart. Users
  recover by asking again ("resend", "forgot password").
- Failed jobs are not retried or kept; a delivery error is only logged.
- Jobs share Puma's database pool.

If emails become important enough to need retries, switch to a durable
queue (Solid Queue in its own process, or a provider-side retry).

## API endpoints

All under `/api/v1`. Endpoints marked **yes** need
`Authorization: Bearer <access_token>`; **cookie** endpoints use the refresh
token cookie instead (see [Authentication](#authentication)). Endpoints marked
with **O** require an allowed `Origin` header. Errors always look like
`{ "errors": { "field_or_base": [ "message", ... ] } }`.

| Method         | Path                                  | Auth   | Notes                                                        |
| -------------- | ------------------------------------- | ------ | ------------------------------------------------------------ |
| POST           | `/signup`                             | O      | `user[username, email, password, password_confirmation]`. 201 with a [session response](#authentication) |
| POST           | `/login`                              | O      | `email`, `password` (login is by email). 200 with a session response |
| POST           | `/auth/refresh`                       | cookie, O | No body. Rotates the refresh cookie and returns a new session response |
| DELETE         | `/auth/logout`                        | cookie, O | Ends this session (its refresh and access tokens) and clears the cookie. Always 204 |
| DELETE         | `/auth/sessions`                      | yes    | Log out everywhere: every token of the user stops working. 204 |
| GET            | `/me`                                 | yes    | Your profile, including email                                |
| PATCH/PUT      | `/me`                                 | yes    | `user[username, email, avatar, remove_avatar]`               |
| PATCH          | `/me/password`                        | yes    | `current_password`, `password`, `password_confirmation`. Returns a new session response; all older tokens stop working |
| POST           | `/password/forgot`                    |        | `email`. Always 202 `{ message }`; emails a reset link if the account exists ([password reset](#password-reset)) |
| POST           | `/password/reset`                     |        | `token`, `password`, `password_confirmation`. 204; signs the user out everywhere |
| POST           | `/email/verify`                       |        | `token` from the verification email. 204 ([email verification](#email-verification)) |
| POST           | `/me/email_verification`              | yes    | No body. Sends the verification email again. 202 `{ message }`; 422 when already verified |
| GET            | `/users/:username`                    |      | Public profile + public articles (paginated, with `excerpt`). No email |
| GET            | `/articles`                           |      | `page`, `per_page` (default 10, max 100), optional `q` ([search](#searching-articles)). Items have `excerpt`, not `body` |
| GET            | `/articles/:id`                       |      | Full raw Markdown `body`                                     |
| POST           | `/articles`                           | yes  | `article[title, body, status, cover_image]`; `body` is Markdown, 10–50,000 characters. Needs a verified email (else 403 `email_verification`) |
| PATCH/PUT      | `/articles/:id`                       | yes  | Author only. Also `article[remove_cover_image]`              |
| DELETE         | `/articles/:id`                       | yes  | Author only                                                  |
| POST           | `/article_images`                     | yes  | Multipart `image` (JPEG/PNG/WebP, max 5 MB). 201 `{ url }` to put in a body as `![alt](url)` ([images in article bodies](#images-in-article-bodies)). Needs a verified email; 60/hour per user |
| POST           | `/articles/:id/like`                  | yes  | Like ([likes](#likes)). Idempotent. 200 `{ liked: true, likes_count }` |
| DELETE         | `/articles/:id/like`                  | yes  | Unlike. Idempotent. 200 `{ liked: false, likes_count }`      |
| GET            | `/me/likes?article_ids=1,2,3`         | yes  | Which of these articles you have liked (max 100 ids). `{ liked_article_ids }` |
| POST           | `/articles/:id/bookmark`              | yes  | Save for later ([bookmarks](#bookmarks)). Idempotent. 200 `{ bookmarked: true, bookmarked_at }` |
| DELETE         | `/articles/:id/bookmark`              | yes  | Remove the bookmark. Idempotent. 200 `{ bookmarked: false, bookmarked_at: null }` |
| GET            | `/me/bookmarks`                       | yes  | Your saved articles, newest saved first. `page`, `per_page`. Items have `excerpt` and `bookmarked_at` |
| GET            | `/me/article_states?article_ids=1,2,3` | yes | Liked **and** bookmarked among these (max 100 ids). `{ liked_article_ids, bookmarked_article_ids }` |
| GET            | `/articles/:article_id/comments`      |      | Top-level comments with their `replies` nested ([comments](#comments-and-replies)) |
| POST           | `/articles/:article_id/comments`      | yes  | `comment[body, status, commenter, parent_id]`; `commenter` is optional and defaults to your username; `parent_id` makes it a reply. Needs a verified email (else 403 `email_verification`) |
| PATCH/PUT      | `/articles/:article_id/comments/:id`  | yes  | The comment's author only. `comment[body]`, nothing else changes. Sets `edited_at` when the text changes; 422 for a deleted comment |
| DELETE         | `/articles/:article_id/comments/:id`  | yes  | The comment's author or the article's author. A comment with replies stays as a placeholder (`deleted: true`, `body: null`) |

Every article `:id` / `:article_id` above accepts the plain id (`5`) or the
id followed by a slug (`5-hoc-rails-co-ban`); see [article slugs](#article-slugs-and-urls).
A comment `:id` is the plain id only: 1–19 digits without a leading zero.
Anything else (`7abc`, `07`, `0`, `abc`) is a 404 `{"errors":{"comment":["not found"]}}`.

### Users and profiles

- **Usernames** are required at signup: 3–30 characters, letters, digits and
  underscores only. They are unique **case-insensitively** (`Alice` and
  `alice` cannot both exist; a unique index on `lower(username)` enforces
  it), but the case you choose is kept for display. `/users/:username` looks
  them up case-insensitively.
- Users who existed before usernames were added got one from their email
  prefix (`john.doe@example.com` → `john_doe`, with `_2`, `_3`, ... appended
  if taken). They can change it with `PATCH /me`.
- **`PATCH /me/password`** checks `current_password`. A wrong one returns
  422 with `current_password: ["is incorrect"]`. On success **every session
  of the user is revoked**: all access and refresh tokens issued before stop
  working at once, including the access token used for the request. The
  response is a new session (`{ access_token, expires_in, user }` plus a new
  refresh cookie), so this device continues with it while other devices are
  signed out.
- The email is only ever returned to its owner (signup, login, `GET /me`).
  Public profiles, article authors and comment authors never include it.
- **`email_verified_at`** (owner only, like the email) is `null` until the
  email is verified. Changing the email with `PATCH /me` sets it back to
  `null` and sends a verification email to the new address; see
  [email verification](#email-verification).

### Article bodies (Markdown)

**`body` is raw Markdown; the API never renders or sanitizes HTML — the
frontend is responsible for safe rendering.**

- `body` is stored and returned **exactly as the user typed it**, including
  any inline HTML such as `<script>`. It must be 10–50,000 characters
  (characters, not bytes); otherwise you get 422 with
  `body: ["is too long (maximum is 50000 characters)"]` or `"is too short ..."`.
- The single-article responses (`GET /articles/:id`, and the responses of
  create and update) contain the full `body`.
- Lists (`GET /articles`, `GET /users/:username`) contain an **`excerpt`
  instead of `body`**, to keep responses small. Fetch the article by id to get
  the body.
- `excerpt` is **plain text**: Markdown syntax is stripped (heading, emphasis
  and link text is kept; code blocks, images and HTML tags are removed),
  whitespace is collapsed, and it is cut on a word boundary to at most 200
  characters, ending in `…` when shortened. It is plain text, not sanitized
  HTML, so display it as text (`{{ article.excerpt }}` in Vue), never with
  `v-html`.
- To display `body`, render the Markdown in the browser and sanitize the
  resulting HTML before inserting it into the page (for example with a
  Markdown renderer plus DOMPurify). The API does not do this for you.

### Article slugs and URLs

- Every article has a **`slug`** made from its title: accents removed
  (Vietnamese included, `đ` → `d`), lowercase `[a-z0-9]` words joined by `-`,
  at most 80 characters (cut between words), and `bai-viet` when the title
  has nothing usable (only emoji, say). `"Học Rails cơ bản"` →
  `hoc-rails-co-ban`.
- The server sets it on create and **whenever the title changes**. Clients
  can't set it: `article[slug]` is ignored.
- **`path_param`** is `"<id>-<slug>"` (`"5-hoc-rails-co-ban"`), meant for the
  frontend's page URLs (`/articles/5-hoc-rails-co-ban`).
- Every article `:id` / `:article_id` accepts `5` or `5-<anything>`. **Only the
  leading id is used**:
  - A stale or wrong slug still finds the article, and the response carries
    the current `slug` and `path_param`. Old links keep working after a
    rename, because the id never changes.
  - The API never redirects. A frontend that wants one canonical URL compares
    `path_param` with its own URL and redirects itself.
  - The id is 1–19 digits without a leading zero, followed by `-` or the end.
    `abc`, `0-x`, `05` and `5abc` are a 404 `{"errors":{"article":["not found"]}}`.
  - Visibility is unchanged: someone else's private article is a 404 by id
    and by id-slug alike.
- Slugs are **not unique**. Two articles may share one; the id tells them
  apart. API calls can simply use the plain id.

```powershell
curl.exe -s http://localhost:3000/api/v1/articles/5-hoc-rails-co-ban
# {"id":5,"title":"Học Rails cơ bản","slug":"hoc-rails-co-ban","path_param":"5-hoc-rails-co-ban",...}
curl.exe -s http://localhost:3000/api/v1/articles/5-an-old-title   # same article, same current slug
curl.exe -s http://localhost:3000/api/v1/articles/5abc             # 404
```

### Searching articles

`GET /articles?q=...` runs a full-text search over titles and bodies. There
is no separate search endpoint.

- **Accents and case don't matter**, in either direction: `hoc rails`,
  `HỌC RAILS` and `Học Rails` all find "Học Rails", and `da nang` finds
  "Đà Nẵng" (and the other way round).
- **Every word must match, as a prefix**: `rai` finds "rails", `hoc rai`
  finds "Học Rails", but `ails` doesn't (prefixes only, not word middles).
  There is no stemming and there are no stop words, so it works the same for
  Vietnamese and English.
- **Ordered by relevance, then newest first.** Title matches rank above
  matches in the body only.
- **Same rules as the normal list**: public articles plus your own private
  ones when signed in, never archived articles, the same `page`/`per_page`
  pagination and `meta`. `meta.query` echoes the query that was searched.
- `q` is trimmed (Unicode whitespace too), runs of whitespace become one
  space, and it is cut to **100 characters**. An empty or whitespace-only
  `q` (or a non-string one such as `q[]=x`) gives exactly the normal list,
  without `meta.query`.
- `q` is plain words, not a query language: quotes, `&`, `|`, `!`, `:`,
  `*` and parentheses are ignored, so `rails!` or `"học rails"` search for
  the words. A `q` that contains no words at all (such as `!!!`) returns an
  empty list, not an error.
- Results are the usual list items with the plain-text `excerpt`. There is
  no highlighting and no HTML in search results.

```powershell
$API = "http://localhost:3000/api/v1"

# -G sends the --data-urlencode values as a URL-encoded query string.
curl.exe -s -G "$API/articles" --data-urlencode "q=hoc rails" --data-urlencode "per_page=5"
# {"articles":[{"id":22,"title":"Học Rails căn bản","excerpt":"Bài viết về Đà Nẵng ...", ...}],
#  "meta":{"page":1,"per_page":5,"total_count":1,"total_pages":1,"query":"hoc rails"}}

# Vietnamese input works too, and any word can be a prefix.
curl.exe -s -G "$API/articles" --data-urlencode "q=Đà Nẵng" --data-urlencode "page=2"
curl.exe -s -G "$API/articles" --data-urlencode "q=hoc rai"

# Signed in, your own private articles are searched too.
curl.exe -s -G "$API/articles" -H "Authorization: Bearer $TOKEN" --data-urlencode "q=rails"

# In PowerShell, ConvertFrom-Json makes the result easy to read.
(curl.exe -s -G "$API/articles" --data-urlencode "q=học rails" | ConvertFrom-Json).meta
```

If Vietnamese text in curl's raw output looks garbled in Windows PowerShell
5.1, run `[Console]::OutputEncoding = [Text.Encoding]::UTF8` first. The API
always returns UTF-8. On macOS/Linux use `curl` with the same arguments.

### Likes

Each signed-in user can like an article once.

- **`POST` and `DELETE /articles/:id/like` are idempotent.** Send the state you
  want: liking an article you already like, or unliking one you don't, is
  not an error. Both return 200 with `{ "liked": true|false, "likes_count": n }`,
  where `likes_count` is the current total, including other users' likes
  that arrived at the same time.
- Both need a login (401 without one). You can like only articles you can
  see (the same rule as `GET /articles/:id`), so any other id gives **404**,
  even for an article that exists. That includes your own private and
  archived articles.
- Every article response has **`likes_count`**, **`comments_count`** and
  **`liked_by_me`**. `comments_count` counts **public comments only**
  (replies included, deleted placeholders not), the ones everybody can see,
  so the article's author also sees the public count.
  `liked_by_me` is always `false` for guests.
- **`GET /me/likes?article_ids=1,2,3`** returns the ids you have liked among
  the given ones, for example to fill in the hearts on a page rendered as a
  guest. Ids come back in request order, without duplicates. Unknown ids and
  articles you can't see are left out silently, never reported as an error.
  - The value is comma-separated ids; spaces around commas and repeated ids
    are allowed.
  - Without `article_ids`, or with anything other than positive integers, the
    response is 400. More than **100** distinct ids is also 400 with
    `{"errors":{"article_ids":["must contain at most 100 ids"]}}`.
    `article_ids=` (empty) returns `[]`.
  - To get the bookmarked state as well, use
    [`GET /me/article_states`](#bookmarks) instead: same parameter and rules,
    both answers in one request.
- When a user or an article is deleted, its likes are deleted too.

```powershell
$API = "http://localhost:3000/api/v1"
# $TOKEN: an access token, see "curl examples (PowerShell)" under Authentication.

# Like article 8 (twice is fine) and unlike it.
curl.exe -s -X POST "$API/articles/8/like" -H "Authorization: Bearer $TOKEN"
# {"liked":true,"likes_count":3}
curl.exe -s -X POST "$API/articles/8/like" -H "Authorization: Bearer $TOKEN"
# {"liked":true,"likes_count":3}
curl.exe -s -X DELETE "$API/articles/8/like" -H "Authorization: Bearer $TOKEN"
# {"liked":false,"likes_count":2}

# Which of these have I liked?
curl.exe -s "$API/me/likes?article_ids=8,9,12" -H "Authorization: Bearer $TOKEN"
# {"liked_article_ids":[9,12]}

# The counts and your liked state are in every article response.
curl.exe -s "$API/articles/8" -H "Authorization: Bearer $TOKEN" |
  ConvertFrom-Json | Select-Object id, likes_count, comments_count, liked_by_me

# Without a token: 401. A private article of someone else: 404.
curl.exe -s -o NUL -w "%{http_code}`n" -X POST "$API/articles/8/like"
```

### Bookmarks

Signed-in users can save articles for later and list them again.
Bookmarks are **private**: there is no count, other users never see them,
and article responses don't mention them.

- **`POST` and `DELETE /articles/:id/bookmark` are idempotent**, like likes.
  Both return 200 with `{ "bookmarked": true|false, "bookmarked_at": "..."|null }`.
  `bookmarked_at` is when you first saved the article: saving it again keeps
  that time, so the article doesn't move to the top of your list.
- Both need a login (401 without one), and you can bookmark only articles you
  can see, so any other id gives **404**. That includes your own private and
  archived articles.
- **`GET /me/bookmarks?page=1&per_page=10`** lists your saved articles, most
  recently saved first, as `{ "articles": [...], "meta": {...} }`. Each item
  is the usual list item (`excerpt`, `liked_by_me`, counts, ...) plus
  `bookmarked_at`. Pagination works as for `GET /articles`.
- **When the author makes an article private or archived**, it disappears from
  other users' saved lists (and from `total_count`), but the bookmark is kept:
  it comes back if the article is made public again. Until then, removing it
  gives 404, like any request for an article you can't see. Your own articles
  always stay in your list, private and archived ones included.
- **`GET /me/article_states?article_ids=1,2,3`** returns which of the given
  articles you have liked and which you have bookmarked, for example to fill
  in the icons on a page rendered as a guest:
  `{ "liked_article_ids": [...], "bookmarked_article_ids": [...] }`. The
  parameter, the limit of 100 ids, the 400 errors and the rules (request
  order, no duplicates, unknown and hidden articles silently left out) are
  the same as for [`/me/likes`](#likes), which keeps working.
- When a user or an article is deleted, its bookmarks are deleted too.

```powershell
# Save article 8 (twice is fine: the time stays the same) and remove it.
curl.exe -s -X POST "$API/articles/8/bookmark" -H "Authorization: Bearer $TOKEN"
# {"bookmarked":true,"bookmarked_at":"2026-11-28T09:15:02.481Z"}
curl.exe -s -X DELETE "$API/articles/8/bookmark" -H "Authorization: Bearer $TOKEN"
# {"bookmarked":false,"bookmarked_at":null}

# My saved articles.
curl.exe -s "$API/me/bookmarks?per_page=5" -H "Authorization: Bearer $TOKEN" |
  ConvertFrom-Json | Select-Object -ExpandProperty articles | Select-Object id, title, bookmarked_at

# Liked and bookmarked state of a page of articles, in one request.
curl.exe -s "$API/me/article_states?article_ids=8,9,12" -H "Authorization: Bearer $TOKEN"
# {"liked_article_ids":[9,12],"bookmarked_article_ids":[8]}
```

### Comments and replies

Comments have **one level of replies**, as on Facebook or YouTube: a
top-level comment and, under it, a flat list of replies.

- **`GET /articles/:id/comments`** returns `{ "comments": [...] }`: the
  top-level comments, oldest first, each with a `replies` array, also oldest
  first. Only top-level comments in this list carry `replies`; replies never
  do. The whole tree comes from one query, however many threads there are.
- **Replying**: `POST /articles/:id/comments` with `comment[parent_id]`.
  - To a top-level comment: the reply goes under it, with `reply_to: null`.
  - **To a reply**: the new comment goes under the same top-level comment
    (its `parent_id` is the top-level comment's id, not the reply's), and
    `reply_to` is `{ "id", "username" }` of the reply's author, so the
    frontend can show "@username". `reply_to` becomes `null` if that user is
    deleted.
  - The parent must be a comment you can see on that article: a missing,
    malformed, hidden or other article's `parent_id` is a **404**
    `{"errors":{"comment":["not found"]}}`. Without `parent_id` (or with
    `null`) the comment is top-level.
  - A reply to a private or archived comment takes that status (only the
    article's author can see, and so reply to, such a comment).
- **Visibility** is the same as for top-level comments: the article's author
  sees everything, everyone else only public comments and replies.
- **Editing**: `PATCH /articles/:id/comments/:id` with `comment[body]`, by
  the comment's author only (403 for anyone else, the article's author
  included). Only the body changes. `edited_at` is set when the text really
  changes, and stays `null` otherwise; use it, not `updated_at`, for an
  "edited" label. It returns the comment (without `replies`).
- **Deleting**: `DELETE /articles/:id/comments/:id`, by the comment's author
  or the article's author (403 for anyone else). Returns 204.
  - A comment **without replies** is deleted for good.
  - A comment **with replies** stays as a placeholder so the thread keeps
    its replies: `deleted: true`, `body: null` (the text is erased, not
    hidden). It can't be edited or replied to directly (422), but its
    replies can still be answered. Deleting it again changes nothing.
  - When the last reply under a placeholder is deleted, the placeholder
    goes too. A placeholder whose replies you can't see is not listed.
- **`comments_count`** on articles counts public comments, replies
  included, and not deleted placeholders.
- Comment ids in URLs are plain ids (`7`); `7abc`, `07`, `0` and `abc` are a
  404 `{"errors":{"comment":["not found"]}}`.

```powershell
# $TOKEN: an access token, see "curl examples (PowerShell)" under Authentication.
# Form fields avoid PowerShell's quoting of JSON.
$API = "http://localhost:3000/api/v1"

# Reply to comment 3 on article 8, then reply to that reply (id 4).
curl.exe -s -X POST "$API/articles/8/comments" -H "Authorization: Bearer $TOKEN" `
  --data-urlencode "comment[body]=Agreed" -d "comment[parent_id]=3"
# {"id":4,"parent_id":3,"reply_to":null,...}
curl.exe -s -X POST "$API/articles/8/comments" -H "Authorization: Bearer $TOKEN" `
  --data-urlencode "comment[body]=Me too" -d "comment[parent_id]=4"
# {"id":5,"parent_id":3,"reply_to":{"id":2,"username":"bob"},...}

# Edit your comment, then delete it.
curl.exe -s -X PATCH "$API/articles/8/comments/5" -H "Authorization: Bearer $TOKEN" `
  --data-urlencode "comment[body]=Me too, thanks"
# {"id":5,"body":"Me too, thanks","edited_at":"2026-11-28T10:02:11.120Z",...}
curl.exe -s -X DELETE "$API/articles/8/comments/5" -H "Authorization: Bearer $TOKEN"   # 204
```

### JSON shapes

```jsonc
// Session response: signup, login, POST /auth/refresh, PATCH /me/password
{ "access_token": "eyJhbGciOiJIUzI1NiJ9...", "expires_in": 900, "user": { /* as GET /me */ } }

// GET /me (and the "user" of a session response)
// "email_verified_at" is null until the email is verified.
{ "id": 1, "username": "alice", "email": "alice@example.com", "email_verified_at": "...",
  "avatar": { "thumb": "/rails/active_storage/...", "tiny": "/rails/active_storage/..." },
  "created_at": "..." }

// POST /password/forgot (202), POST /me/email_verification (202)
{ "message": "..." }

// GET /users/alice
{ "user": { "id": 1, "username": "alice", "avatar": null, "created_at": "..." },
  "articles": [ ... ], "meta": { "page": 1, "per_page": 10, "total_count": 1, "total_pages": 1 } }

// An article (GET /articles/:id, create, update): "body" is the raw Markdown
// "slug" follows the title; "path_param" is "<id>-<slug>", for page URLs.
{ "id": 8, "title": "...", "slug": "hello", "path_param": "8-hello",
  "body": "# Hello\n\nSome **Markdown**...", "status": "public", "user_id": 1,
  "author": { "id": 1, "username": "alice", "avatar": { "thumb": "...", "tiny": "..." } },
  "cover_image": { "card": "/rails/active_storage/...", "detail": "/rails/active_storage/..." },
  "likes_count": 3, "comments_count": 1, "liked_by_me": false,
  "created_at": "...", "updated_at": "..." }

// GET /articles?q=hoc+rails: the same list, most relevant first, plus meta.query
{ "articles": [ ... ], "meta": { "page": 1, "per_page": 10, "total_count": 1, "total_pages": 1, "query": "hoc rails" } }

// An article in a list (GET /articles, GET /users/:username): "excerpt" instead of "body"
{ "id": 8, "title": "...", "slug": "hello", "path_param": "8-hello",
  "excerpt": "Hello Some Markdown...", "status": "public", "user_id": 1,
  "author": { ... }, "cover_image": { ... }, "likes_count": 3, "comments_count": 1, "liked_by_me": true,
  "created_at": "...", "updated_at": "..." }

// POST and DELETE /articles/:id/like
{ "liked": true, "likes_count": 3 }

// GET /me/likes?article_ids=8,9,12
{ "liked_article_ids": [ 9, 12 ] }

// POST and DELETE /articles/:id/bookmark
{ "bookmarked": true, "bookmarked_at": "..." }
{ "bookmarked": false, "bookmarked_at": null }

// GET /me/bookmarks: list items plus "bookmarked_at", most recently saved first
{ "articles": [ { "id": 8, "title": "...", "excerpt": "...", /* as in GET /articles */ "bookmarked_at": "..." } ],
  "meta": { "page": 1, "per_page": 10, "total_count": 1, "total_pages": 1 } }

// GET /me/article_states?article_ids=8,9,12
{ "liked_article_ids": [ 9, 12 ], "bookmarked_article_ids": [ 8 ] }

// A comment (POST and PATCH /articles/:id/comments, and each reply in a thread).
// "author" is null for old comments that predate user links; "parent_id" and
// "reply_to" are null for top-level comments; "edited_at" is null until the
// text is edited; a deleted placeholder has "deleted": true and "body": null.
{ "id": 3, "article_id": 8, "parent_id": null, "commenter": "bob", "body": "...", "status": "public",
  "author": { "id": 2, "username": "bob", "avatar_url": "/rails/active_storage/..." },
  "reply_to": null, "deleted": false, "edited_at": null,
  "created_at": "...", "updated_at": "..." }

// GET /articles/:id/comments: top-level comments, each with its replies
{ "comments": [
  { "id": 3, "parent_id": null, /* ...as above... */ "replies": [
    { "id": 4, "parent_id": 3, "reply_to": null, /* ... */ },
    { "id": 5, "parent_id": 3, "reply_to": { "id": 2, "username": "bob" }, /* ... */ } ] } ] }
```

`avatar` and `cover_image` are `null` when no image is set, and so is a
comment author's `avatar_url`.

| Image        | Variant  | Size                                   |
| ------------ | -------- | -------------------------------------- |
| Avatar       | `thumb`  | 128×128, cropped to fill               |
| Avatar       | `tiny`   | 40×40, cropped to fill (for comments)  |
| Cover image  | `card`   | 800×450 (16:9), cropped to fill        |
| Cover image  | `detail` | fits within 1600×900, never cropped    |

Only these variants are served; the original upload is never exposed.

## Uploading images

Images are sent as **`multipart/form-data`**, not JSON. Put the file in a form
field named like the attribute, nested under the resource (`user[avatar]`,
`article[cover_image]`), next to the other fields. The access token stays in
the `Authorization` header. Let the HTTP client set the `Content-Type` header
itself, because it includes the multipart boundary. Don't set it by hand.

In the browser:

```js
const form = new FormData()
form.append('article[title]', 'Hello')
form.append('article[body]', 'An article with a cover image.')
form.append('article[cover_image]', fileInput.files[0])

await fetch('/api/v1/articles', {
  method: 'POST',
  headers: { Authorization: `Bearer ${token}` }, // no Content-Type!
  body: form,
})
```

**Rules for every upload** (422 with the usual error format otherwise):

- Only **JPEG, PNG or WebP**. The type is detected from the file's contents
  (its signature bytes), not from its name or the declared `Content-Type`,
  so a renamed text file is rejected and a mislabelled image is stored under
  its real type.
  `{ "errors": { "avatar": [ "must be a JPEG, PNG or WebP image" ] } }`
- At most **5 MB**. `{ "errors": { "cover_image": [ "must be 5 MB or smaller" ] } }`
- The value must be an actual file. Any other value, such as a string, gets
  `[ "must be a file uploaded as multipart/form-data" ]`. (Active Storage
  would treat a string as a blob id, which would let a client attach someone
  else's image.)
- An empty file field means "no change". To delete an image, send
  `remove_avatar=true` / `remove_cover_image=true` (this also works in a JSON
  body). If a new file is sent too, the new file wins.
- A request with an invalid image saves nothing, not even its other fields.

### curl examples

On Windows PowerShell call `curl.exe`, not `curl` (an alias for
`Invoke-WebRequest` in Windows PowerShell 5.1). `-F` makes curl send
multipart/form-data, and `@path` attaches a file. Get an access token first
(see [Authentication](#authentication) for refreshing it after 15 minutes):

```powershell
$TOKEN = (curl.exe -s -X POST http://localhost:3000/api/v1/login -H "Origin: http://localhost:5173" `
  -H "Content-Type: application/json" `
  -d '{\"email\":\"alice@example.com\",\"password\":\"password123\"}' | ConvertFrom-Json).access_token
```

**Avatar: upload or replace** (`PATCH /api/v1/me`, other profile fields optional):

```powershell
curl.exe -X PATCH http://localhost:3000/api/v1/me -H "Authorization: Bearer $TOKEN" `
  -F "user[avatar]=@test/fixtures/files/avatar.png" `
  -F "user[username]=alice"
```

**Avatar: remove:**

```powershell
curl.exe -X PATCH http://localhost:3000/api/v1/me -H "Authorization: Bearer $TOKEN" `
  -F "user[remove_avatar]=true"
```

**Article with a cover image** (`POST /api/v1/articles`):

```powershell
curl.exe -X POST http://localhost:3000/api/v1/articles -H "Authorization: Bearer $TOKEN" `
  -F "article[title]=Hello" `
  -F "article[body]=An article with a cover image." `
  -F "article[status]=public" `
  -F "article[cover_image]=@test/fixtures/files/cover.jpg"
```

**Replace an article's cover image** (`PATCH /api/v1/articles/:id`):

```powershell
curl.exe -X PATCH http://localhost:3000/api/v1/articles/8 -H "Authorization: Bearer $TOKEN" `
  -F "article[cover_image]=@test/fixtures/files/photo.webp"
```

**Remove an article's cover image:**

```powershell
curl.exe -X PATCH http://localhost:3000/api/v1/articles/8 -H "Authorization: Bearer $TOKEN" `
  -F "article[remove_cover_image]=true"
```

A wrong file type, even with a forced content type, is rejected:

```powershell
curl.exe -X PATCH http://localhost:3000/api/v1/me -H "Authorization: Bearer $TOKEN" `
  -F "user[avatar]=@test/fixtures/files/not_an_image.png;type=image/png"
# 422 {"errors":{"avatar":["must be a JPEG, PNG or WebP image"]}}
```

### Images in article bodies

An article body can show images with ordinary Markdown, `![alt](url)`, where
`url` comes from uploading the file first:

1. `POST /api/v1/article_images` with the file in a multipart field named
   `image` (no `article[...]` nesting). Same rules as every upload above: JPEG,
   PNG or WebP detected from the bytes, at most 5 MB, a real file (422
   `{ "errors": { "image": [...] } }` otherwise; a missing field is 400). It
   needs a verified email (403 `email_verification`) and is limited to 60
   uploads per hour per user (429).
2. The response is `201 { "url": "/rails/active_storage/representations/proxy/<signed blob id>/<variant key>/image.jpg" }`:
   a relative proxy path to a copy shrunk to fit 1600×1600 (never larger than
   the original), like the cover image URLs. It doesn't expire, it never points
   at R2 directly, and it works right away (for a preview before saving).
3. Put the URL in the body and save the article as usual.

When an article is created, or updated with a changed `body`, the API looks
for these URLs anywhere in the body and **attaches every image that the
article's author uploaded** to the article:

- Attached images are **deleted with the article**. An image removed from the
  body is deleted after that save, unless another article uses it too.
- URLs of images the author didn't upload (another user's upload, an avatar,
  a cover) are left in the body but never attached, so this article never
  deletes them.
- At most **20 different images** per body (counting every image URL of this
  API in it). More is a 422 `{ "errors": { "body": [ "can contain at most 20 images" ] } }`.
- The article JSON has no extra field: the images are only in the `body`.
- `excerpt` never contains them: image syntax, alt text included, is removed.

```powershell
$IMG = (curl.exe -s -X POST http://localhost:3000/api/v1/article_images -H "Authorization: Bearer $TOKEN" `
  -F "image=@test/fixtures/files/cover.jpg" | ConvertFrom-Json).url
curl.exe -X POST http://localhost:3000/api/v1/articles -H "Authorization: Bearer $TOKEN" `
  -F "article[title]=With a picture" `
  -F "article[body]=Look at this: ![a cover]($IMG)"
```

### Known limitations

- **Unused uploads stay in storage (R2) for good.** An image uploaded with
  `POST /article_images` that never ends up in a saved body (the user removed
  it before saving, or left the page) is never attached, so nothing deletes
  it. There is no cleanup job yet. One would find them with
  `ActiveStorage::Blob.unattached` (with a minimum age, say a day) and purge
  them; the uploader's user id is in each blob's `custom_metadata["uploader"]`.
- Images in comments aren't supported: comments are plain text.

## Image URLs and routing (`/rails/active_storage/*`)

Image URLs in responses are **relative paths** such as
`/rails/active_storage/representations/proxy/<signed blob id>/<variant key>/avatar.png`.
The frontend uses them as they are (`<img :src="article.cover_image.card">`),
because it is served from the same origin as the API.

These are Active Storage **proxy** URLs: Rails reads the file from storage
and streams it, so the R2 bucket stays private and the browser never talks
to R2. The first request for a variant generates it with libvips, stores it
in the bucket and records it in the database; after that it is only streamed.
Responses carry `Cache-Control: public, max-age=..., immutable`. The URL
changes whenever the image does, so the URLs can be cached forever.

**`/rails/active_storage/*` must therefore reach Rails, exactly like `/api/*`:**

- **Development:** the Vite dev server must proxy it too. In
  `blog-ui/vite.config.ts`:

  ```ts
  proxy: {
    '/api': { target: 'http://localhost:3000', changeOrigin: true },
    '/rails/active_storage': { target: 'http://localhost:3000', changeOrigin: true },
  },
  ```

- **Production:** the Nuxt app on Cloudflare Workers must forward both
  prefixes to the Rails service on Render and serve everything else itself.
  See [Deploying to Render](#deploying-to-render) for what that proxy must
  pass through. Because the image responses are `public, immutable`, the
  Worker may also cache them at the edge to save round-trips to Render.

Only the read-only variant route is enabled. Active Storage's other routes,
including its unauthenticated direct-upload endpoint
(`POST /rails/active_storage/direct_uploads`), are switched off
(`config.active_storage.draw_routes = false`). The URLs are signed with
`SECRET_KEY_BASE`: rotating it invalidates every image URL in cached pages.

## Production storage: Cloudflare R2

The production container's disk is ephemeral, so **uploads never go to local
disk in production**: `config.active_storage.service = :cloudflare` stores
them in R2 through its S3-compatible API (`aws-sdk-s3`). Variant processing only
uses short-lived temp files. Settings come **only from environment variables**
(see `config/storage.yml`). Production refuses to boot if any is missing:

| Variable               | Example / where to find it                                            |
| ---------------------- | --------------------------------------------------------------------- |
| `R2_ENDPOINT`          | `https://<ACCOUNT_ID>.r2.cloudflarestorage.com` (R2 → bucket settings) |
| `R2_BUCKET`            | Bucket name, e.g. `blog-uploads`                                      |
| `R2_ACCESS_KEY_ID`     | R2 API token (Object Read & Write, scoped to the bucket)              |
| `R2_SECRET_ACCESS_KEY` | Secret of that API token                                              |

The bucket does **not** need public access or CORS rules: files are streamed
through Rails, and uploads go through the API. Development uses the `local`
Disk service (`storage/`) and tests the `test` one (`tmp/storage`).

Background work (analysing new uploads, deleting replaced or removed images
from the bucket) uses Active Job's default in-process adapter in production.

## Deploying to Render

Production runs as three pieces:

```
browser ──► Nuxt on Cloudflare Workers ──/api/**, /rails/active_storage/**──► Rails on Render ──► Neon (PostgreSQL)
            (TLS ends here; same origin                                       (Docker, this repo)  └► Cloudflare R2 (images)
             for pages, API and images)
```

Browsers only ever talk to the Worker's origin, so the API needs no CORS, the
refresh cookie is first-party, and image URLs stay relative. `render.yaml` is
a Render Blueprint for the Rails service. It builds the `Dockerfile`, checks
`GET /up` and runs `db:prepare` on every boot (`bin/docker-entrypoint`): on
an empty database it loads `db/schema.rb`, otherwise it runs pending
migrations. Production never seeds (`seeds: false` in `config/database.yml`).

**Migrations run while the previous version is still serving.** A push to
`master` deploys. Render starts the new container, which migrates before Puma
boots, and keeps sending traffic to the old container until the new one
answers `/up`. So every migration must also work with the code that is live
at that moment:
- Add a column as nullable and backfill it in one deploy. Add `NOT NULL` in a
  later deploy, once the live code always writes the column. That is how
  `articles.slug` was added.
- If a migration fails, the new container never boots and the old version
  keeps running. Every migration runs in its own transaction, so the next
  deploy picks up where it stopped.

### 1. Neon (PostgreSQL)

1. Create a project in the region you will use on Render (e.g. AWS
   `ap-southeast-1` with Render `singapore`, `eu-central-1` with `frankfurt`).
   The Render region can't be changed later.
2. Create a database, e.g. `blog` (or keep `neondb`).
3. Copy the **direct** connection string, the one whose host has **no
   `-pooler`** (turn off "Connection pooling" in the Connect dialog). Rails
   keeps its own pool of a few persistent connections, and migrations take a
   session-level advisory lock, which Neon's transaction-mode PgBouncer
   doesn't support.

The schema enables the `unaccent` extension (used by search). Neon supports
it, and the database owner Neon creates is allowed to enable it. On the free
plan the compute suspends when idle, so the first query after a pause takes
a little longer.

### 2. Cloudflare R2 (images)

1. Create a bucket, e.g. `blog-uploads`. It stays **private**: no public
   access and no CORS rules (Rails streams every image).
2. Create an R2 API token with **Object Read & Write** scoped to that bucket.
3. Note the S3 endpoint `https://<ACCOUNT_ID>.r2.cloudflarestorage.com`
   (`https://<ACCOUNT_ID>.eu.r2.cloudflarestorage.com` for an EU-jurisdiction
   bucket).

### 3. Render (Rails)

1. Push this repository to GitHub or GitLab.
2. In Render: **New → Blueprint**, pick the repository. Render reads
   `render.yaml` and asks for the secret values:

   | Variable               | Value                                                       |
   | ---------------------- | ----------------------------------------------------------- |
   | `RAILS_MASTER_KEY`     | Contents of `config/master.key` (never commit it)            |
   | `DATABASE_URL`         | The Neon direct connection string                           |
   | `APP_ORIGIN`           | The frontend's public origin, e.g. `https://blog.example.com` |
   | `R2_ENDPOINT`          | `https://<ACCOUNT_ID>.r2.cloudflarestorage.com`             |
   | `R2_BUCKET`            | The bucket name                                              |
   | `R2_ACCESS_KEY_ID`     | The R2 token's access key id                                 |
   | `R2_SECRET_ACCESS_KEY` | The R2 token's secret                                        |
   | `APP_URL`              | The frontend's URL for links in emails, e.g. `https://blog.example.com` |
   | `MAIL_FROM`            | The sender, e.g. `Blog <no-reply@blog.example.com>` (a domain verified with the provider) |
   | `MAIL_DELIVERY_METHOD` | `brevo` ([email delivery](#email-delivery))                  |
   | `BREVO_API_KEY`        | The Brevo API key (Settings → SMTP & API → API Keys)         |

   The app **refuses to boot** if `RAILS_MASTER_KEY`, `APP_ORIGIN`, any
   `R2_*` value or the email settings are missing, so a misconfigured deploy
   fails its health check instead of going live. Check the deploy log for the
   error message.
3. `PORT` and `HTTP_PORT` are set to `10000` in `render.yaml`: Thruster (the
   image's `CMD`) listens there and runs Puma on port 3000 behind it. Leave
   them as they are.

Change `plan` and `region` in `render.yaml` before creating the Blueprint if
needed. The free plan sleeps after 15 minutes without traffic and takes about
a minute to wake up. Use `starter` or above for a service that stays up.

Check the deployment directly (this is only for you; browsers go through the
Worker):

```powershell
$RENDER = "https://blog-api.onrender.com"   # your service URL
curl.exe -i "$RENDER/up"
curl.exe -s "$RENDER/api/v1/articles"
# Login checks the Origin header, so send the frontend's origin:
curl.exe -s -X POST "$RENDER/api/v1/login" -H "Origin: https://blog.example.com" `
  -H "Content-Type: application/json" -d '{\"email\":\"you@example.com\",\"password\":\"...\"}'
```

Production has no demo accounts. Create the first user through
`POST /api/v1/signup`, then open the link in the verification email (the
user can't write articles or comments before that).

### 4. The Worker proxy (Nuxt on Cloudflare Workers)

The frontend forwards `/api/**` and `/rails/active_storage/**` to the Render
service URL and serves everything else itself. Whatever does the proxying
(Nuxt `routeRules` with `proxy`, or a server route calling `proxyRequest`),
it must:

- **Send the Render host, not the browser's.** Render routes requests by
  `Host`, so the upstream request must go to `blog-api.onrender.com` with that
  `Host` header.
- **Pass `Origin` and `Cookie` through unchanged.** Login, signup, refresh and
  logout return 403 without an allowed `Origin`, which must match
  `APP_ORIGIN` exactly (scheme, host and port). Refresh and logout need the
  `refresh_token` cookie.
- **Pass `Set-Cookie` back unchanged.** Don't add a `Domain` or rewrite the
  `Path`. The cookie (`Path=/api/v1/auth`, `Secure`, `HttpOnly`,
  `SameSite=Strict`) then belongs to the frontend's origin.
- **Pass `Authorization`, the method and the body through**, including
  multipart bodies up to 5 MB for uploads.
- **Never cache `/api/**`.** Responses can depend on the access token, and
  session responses are `Cache-Control: no-store`. `/rails/active_storage/**`
  responses are `public, immutable` and safe to cache.

Rails runs with `config.assume_ssl = true` (TLS ends at Cloudflare, and Render
forwards plain HTTP), which it needs in order to set the `Secure` cookie.

The Render URL is public, so anyone can also call the API there directly.
That is equivalent to calling it through the Worker: without CORS, other
sites' scripts can't read the responses, and the cookie endpoints check
`Origin`.

## Manual API testing

A Postman collection is in `postman/blog_api.postman_collection.json`.

The collection signs up a fresh user, which is **unverified**, so creating
articles and comments needs one manual step: after "Sign up", open the
verification email (letter_opener shows it in the browser, copies are in
`tmp/letter_opener`), copy the `token` from its link into the collection
variable `verificationToken`, and run "Verify email". The password reset
requests at the end of the "Password" folder work the same way with
`resetToken`.
