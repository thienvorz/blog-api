# Blog API

API-only Rails 8.1 app (Ruby 4.0) serving a JSON blog API under `/api/v1`:
users, bearer-token auth, articles written in Markdown, and nested comments.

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

`db/seeds.rb` refuses to run in production, because it creates accounts with
known passwords.

## API endpoints

All under `/api/v1`. Authenticated endpoints need `Authorization: Bearer <token>`
(from signup or login). Errors always look like
`{ "errors": { "field_or_base": [ "message", ... ] } }`.

| Method         | Path                                  | Auth | Notes                                                        |
| -------------- | ------------------------------------- | ---- | ------------------------------------------------------------ |
| POST           | `/signup`                             |      | `user[username, email, password, password_confirmation]`     |
| POST           | `/login`                              |      | `email`, `password` (login is by email)                      |
| DELETE         | `/logout`                             | yes  | Revokes the token used for the request                       |
| GET            | `/me`                                 | yes  | Your profile, including email                                |
| PATCH/PUT      | `/me`                                 | yes  | `user[username, email, avatar, remove_avatar]`               |
| PATCH          | `/me/password`                        | yes  | `current_password`, `password`, `password_confirmation`      |
| GET            | `/users/:username`                    |      | Public profile + public articles (paginated, with `excerpt`). No email |
| GET            | `/articles`                           |      | `page`, `per_page` (default 10, max 100). Items have `excerpt`, not `body` |
| GET            | `/articles/:id`                       |      | Full raw Markdown `body`                                     |
| POST           | `/articles`                           | yes  | `article[title, body, status, cover_image]`; `body` is Markdown, 10–50,000 characters |
| PATCH/PUT      | `/articles/:id`                       | yes  | Author only. Also `article[remove_cover_image]`              |
| DELETE         | `/articles/:id`                       | yes  | Author only                                                  |
| GET            | `/articles/:article_id/comments`      |      |                                                              |
| POST           | `/articles/:article_id/comments`      | yes  | `comment[body, status, commenter]`; `commenter` is optional and defaults to your username |
| DELETE         | `/articles/:article_id/comments/:id`  | yes  | Article's author only                                        |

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
  422 with `current_password: ["is incorrect"]`. On success **every other
  token of the user is revoked**: other devices are signed out, while the token
  used for the request keeps working.
- The email is only ever returned to its owner (signup, login, `GET /me`).
  Public profiles, article authors and comment authors never include it.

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

### JSON shapes

```jsonc
// GET /me (and the "user" of signup/login)
{ "id": 1, "username": "alice", "email": "alice@example.com",
  "avatar": { "thumb": "/rails/active_storage/...", "tiny": "/rails/active_storage/..." },
  "created_at": "..." }

// GET /users/alice
{ "user": { "id": 1, "username": "alice", "avatar": null, "created_at": "..." },
  "articles": [ ... ], "meta": { "page": 1, "per_page": 10, "total_count": 1, "total_pages": 1 } }

// An article (GET /articles/:id, create, update): "body" is the raw Markdown
{ "id": 8, "title": "...", "body": "# Hello\n\nSome **Markdown**...", "status": "public", "user_id": 1,
  "author": { "id": 1, "username": "alice", "avatar": { "thumb": "...", "tiny": "..." } },
  "cover_image": { "card": "/rails/active_storage/...", "detail": "/rails/active_storage/..." },
  "created_at": "...", "updated_at": "..." }

// An article in a list (GET /articles, GET /users/:username): "excerpt" instead of "body"
{ "id": 8, "title": "...", "excerpt": "Hello Some Markdown...", "status": "public", "user_id": 1,
  "author": { ... }, "cover_image": { ... }, "created_at": "...", "updated_at": "..." }

// A comment ("author" is null for old comments that predate user links)
{ "id": 3, "article_id": 8, "commenter": "bob", "body": "...", "status": "public",
  "author": { "id": 2, "username": "bob", "avatar_url": "/rails/active_storage/..." },
  "created_at": "...", "updated_at": "..." }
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
`article[cover_image]`), next to the other fields. The token stays in the
`Authorization` header. Let the HTTP client set the `Content-Type` header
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
multipart/form-data, and `@path` attaches a file. Get a token first:

```powershell
curl.exe -X POST http://localhost:3000/api/v1/login -H "Content-Type: application/json" `
  -d '{\"email\":\"alice@example.com\",\"password\":\"password123\"}'
$TOKEN = "<token from the response>"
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

- **Production:** the Cloudflare Worker in front of the container must
  forward both prefixes to the Rails container and serve everything else
  (the frontend build) from its static assets, for example:

  ```js
  const url = new URL(request.url)
  if (url.pathname.startsWith('/api/') || url.pathname.startsWith('/rails/active_storage/')) {
    return getContainer(env.BLOG_API).fetch(request) // the Rails container
  }
  return env.ASSETS.fetch(request) // the Vue app
  ```

  Pass the request through unchanged (method, headers and the multipart
  body), so uploads to `/api/*` work. Because the image responses are
  `public, immutable`, the Worker may also cache them at the edge (e.g. with
  the Cache API) to save container round-trips.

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

## Manual API testing

A Postman collection is in `postman/blog_api.postman_collection.json`.
