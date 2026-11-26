# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

API-only Rails 8.1 app (`config.api_only = true`, Ruby 4.0, PostgreSQL 17) serving a JSON blog API under `/api/v1`: users with usernames and avatars, bearer-token auth, profiles (`/me`, `/users/:username`), articles with Markdown bodies and cover images, and nested comments. Images use Active Storage (Disk in dev/test, Cloudflare R2 in production). No views besides mailer/PWA defaults. README.md documents every endpoint, the JSON shapes and curl examples for uploads. A Postman collection for manual testing lives in `postman/blog_api.postman_collection.json`.

## Database

PostgreSQL runs in Docker (`docker-compose.yml`, service `db`, `postgres:17`, port 5432, user/password `postgres`/`postgres`, named volume `postgres_data`). Rails itself runs directly on the host, not in Docker.

- **`docker compose up -d` must be running before any Rails command that touches the database** (`db:*`, `test`, `server`, `runner`, `console`). If Docker Desktop isn't running, start it first. A connection-refused error on port 5432 means the container is down.
- Databases: `blog_development`, `blog_test`. psql: `docker compose exec db psql -U postgres blog_development`
- `config/database.yml`: dev/test read `DATABASE_HOST`/`DATABASE_PORT`/`DATABASE_USERNAME`/`DATABASE_PASSWORD` (defaults match the container); production uses `DATABASE_URL` only (Neon in deployment). Single database in production: no separate Solid Cache/Queue/Cable databases.
- `db/seeds.rb` is idempotent (records are keyed by email / author+title / article+commenter+body) and aborts in production. Demo logins: `alice@`, `bob@`, `carol@example.com` (usernames `alice`, `bob`, `carol`), password `password123`.
- On a fresh database `db:migrate` loads `db/schema.rb` instead of running migrations, so keep `schema.rb` dumped from PostgreSQL (foreign keys are `bigint`).
- PostgreSQL rejects NUL bytes in strings, so `ApplicationController#reject_null_bytes` returns 400 for any param containing `\0`. Article pagination clamps `page` to `MAX_PAGE` so OFFSET can't overflow `bigint`.
- `Gemfile.lock` lists both `x64-mingw-ucrt` (local Windows) and `x86_64-linux` (CI and the production Docker image). Keep both when updating gems.

## Commands

On Windows run Rails as `ruby bin\rails ...` (PowerShell); the forms below are the POSIX equivalents.

- Start the database first: `docker compose up -d`
- Setup: `bin/setup` (`--skip-server` to skip starting it); server: `bin/dev` or `bin/rails server`
- Seed: `bin/rails db:seed` (prints the demo accounts)
- All tests: `bin/rails test` (CI uses `bin/rails db:test:prepare test`). **On Windows, after any migration run `ruby bin\rails db:test:prepare` first**: Rails auto-refreshes the test schema via `system("bin/rails ...")`, which fails on Windows, and the suite then aborts with "Migrations are pending".
- Single file: `bin/rails test test/controllers/api/v1/articles_controller_test.rb`
- Single test: `bin/rails test test/models/article_test.rb:12` (line number) or `-n "/pattern/"`
- Lint: `bin/rubocop` (rubocop-rails-omakase style, e.g. spaces inside array brackets `[ a, b ]`, indented `private` methods)
- Security: `bin/brakeman --no-pager`, `bin/bundler-audit`
- Full local CI (setup, lint, audits, tests, seed replant): `bin/ci` — steps defined in `config/ci.rb`

On Windows, libvips prints `VIPS-WARNING ... unable to load vips-*.dll` (optional modules), and the test run may print `Errno::EACCES` tempfile-finalizer warnings for `image_processing*` files (vips still holds them open). Both are harmless noise, not failures.

Tests run in parallel only where `fork` exists (each worker gets its own `blog_test-N` database); on Windows they run serially. CI (`.github/workflows/ci.yml`) runs a `postgres:17` service container for the test job.

## Architecture

**Auth** (`ApplicationController`, `ApiToken`): `Authorization: Bearer <token>`. Tokens are random strings; only a SHA-256 `token_digest` is stored, with a 30-day TTL. The plaintext is only available on the object returned by `ApiToken.issue!`, and is returned to the client once via `UserSerializer.with_token` on signup/login. Logout destroys only the token used for that request; `PATCH /me/password` (requires `current_password`) deletes all of the user's *other* tokens. `current_user` never fails the request; controllers opt in with `before_action :authenticate_user!`.

**Visibility** (`Visible` concern, shared by `Article` and `Comment`): `status` is one of `public`/`private`/`archived`. `Article.visible_to(user)` = public articles plus all of the user's own. Rules enforced in controllers:
- Article lookups go through `visible_to`, so invisible articles return **404, not 403** (to avoid leaking ids). Comments controller scopes its parent article the same way.
- Article index excludes archived even for the author (authors can still fetch them by id); paginated with `page`/`per_page` (default 10, max 100) and a `meta` block.
- Only the author may update/destroy an article (`forbid!` → 403). Only the article's author sees non-public comments and may delete comments. Creating a comment requires login; the comment gets `user` = current user (`comments.user_id`, nullable: older comments have none, and the FK nullifies on user delete). `commenter` is a free-text display name that defaults to the username.

**Article bodies (Markdown)**: body is raw Markdown; the API never renders or sanitizes HTML — the frontend is responsible for safe rendering. `articles.body` stores the text exactly as typed (inline HTML included) and single-article responses return it unchanged. Don't add a Markdown renderer, an HTML sanitizer or an `html`/`body_html` field to the API. Length is `Article::BODY_LENGTH` (10..50_000 characters). Lists return `excerpt` instead of `body`: plain text made by `MarkdownExcerpt` (`app/serializers/markdown_excerpt.rb`). It strips Markdown syntax and HTML tags and truncates to 200 chars on a word boundary with "…". It's a regex-based best effort, not a CommonMark parser, and bodies are untrusted input of up to 50k chars, so every pattern must stay linear-time (no backreferences); `test/serializers/markdown_excerpt_test.rb` asserts `Regexp.linear_time?` on all its regex constants.

**Errors**: every error response has the shape `{ "errors": { field_or_base: [messages] } }`. Use the `ApplicationController` helpers: `render_errors`, `render_validation_errors(record)` (422 `:unprocessable_content`), `forbid!`; `RecordNotFound` → 404 and `ParameterMissing` → 400 are handled by `rescue_from`.

**Users**: `username` is required, 3–30 chars of `[A-Za-z0-9_]`, case preserved but unique case-insensitively (model validation + unique index `index_users_on_lower_username` + check constraint `users_username_format`). Look users up with `User.find_by_username!` (uses the `lower()` index). Login stays by email. Existing users were backfilled by the data migration `BackfillUsernames` (email prefix, `_2`/`_3` suffix on collision) before NOT NULL was added. `ApplicationController` maps `RecordNotUnique` on the email/username indexes to a 422 (`UNIQUE_INDEX_FIELDS`), so races don't 500. The email is private: only `UserSerializer.call` (signup/login/`/me`) includes it; `profile`/`author` and comment authors never do.

**Uploads** (`ImageAttachment` concern, `has_one_attached_image name, variants: {...}`): `User#avatar` (variants `thumb` 128×128, `tiny` 40×40) and `Article#cover_image` (`card` 800×450 fill, `detail` limit 1600×900). Every upload is validated: JPEG/PNG/WebP detected from the **file signature bytes** (not the extension or declared type, since Marcel falls back to the extension), max 5 MB (`MAX_BYTE_SIZE`). These are normal model errors, so they give 422 in the standard format. Controllers must pass permitted params through `attachment_params(attrs, :avatar)`: it keeps only real `UploadedFile`s, treats blank as "no change", turns `remove_<name>=true` into detaching, and raises `InvalidUpload` (422) for anything else (a string would be resolved as a signed blob id, i.e. attaching another user's blob). Uploads are multipart/form-data. Variants are processed lazily by libvips on first request.

**Active Storage routing and storage**: `config.active_storage.draw_routes = false`, because the engine's routes include an unauthenticated `POST /rails/active_storage/direct_uploads`. `config/routes.rb` draws only `rails_blob_representation_proxy` (variants, streamed through Rails); originals are never linked. `ImageUrls` builds **relative** proxy paths (`/rails/active_storage/representations/proxy/...`) because the frontend is same-origin. **`/rails/active_storage/*` must be routed to Rails like `/api/*`**: by the Vite proxy in development (`blog-ui/vite.config.ts`) and by the Cloudflare Worker in production. Storage services (`config/storage.yml`): `local` (dev, `storage/`), `test` (`tmp/storage`, wiped after each run), `cloudflare` (production: the S3 service against R2, configured only from `R2_ENDPOINT`, `R2_BUCKET`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`; `config/initializers/active_storage.rb` refuses to boot production without them). The production container disk is ephemeral, so never point production at a Disk service.

**Serialization**: plain modules in `app/serializers/` with `module_function def call(record)` returning hashes — no serializer gem. Image fields are `{ variant: path }` hashes or `null` (`ImageUrls.variants`). `ArticleSerializer.call` (show/create/update) includes the full `body`; `ArticleSerializer.list_item` (index, `/users/:username`) has `excerpt` in its place, otherwise the same keys. Articles embed `author` (`UserSerializer.author`) and `cover_image`; comments embed `author: { id, username, avatar_url }` (tiny avatar) or `null`. Preload in lists (`Article.with_serialized_associations`, `includes(user: { avatar_attachment: :blob })`). Pagination (`page`/`per_page`/`meta`, `MAX_PAGE`) lives in the `Paginatable` controller concern. Tests assert the exact key set of responses, so update tests when adding fields.

**Tests**: Minitest with fixtures (`users(:alice)`, `users(:bob)`, `articles(:alice_private)`, etc.). Integration tests get `ApiTestHelpers` from `test/test_helper.rb`: `auth_headers(user_or_token)` issues a real token, `json` parses the response, `assert_unauthorized` checks a 401 plus the `WWW-Authenticate` header. For uploads: `upload("avatar.png", declared_type)` builds a multipart file from `test/fixtures/files` (in binary mode, because text mode corrupts PNGs on Windows), `oversized_png_upload` is a >5 MB file with a PNG signature, and `ACTIVE_STORAGE_VARIANT_PATH` matches a relative variant URL. Fixture images: `avatar.png`, `cover.jpg`, `photo.webp`, `image.gif` (a real image of a disallowed type), `not_an_image.png` (text).
