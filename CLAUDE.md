# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

API-only Rails 8.1 app (`config.api_only = true`, Ruby 4.0, PostgreSQL 17) serving a JSON blog API under `/api/v1`: users, bearer-token auth, articles, and nested comments. No views besides mailer/PWA defaults. A Postman collection for manual testing lives in `postman/blog_api.postman_collection.json`.

## Database

PostgreSQL runs in Docker (`docker-compose.yml`, service `db`, `postgres:17`, port 5432, user/password `postgres`/`postgres`, named volume `postgres_data`). Rails itself runs directly on the host, not in Docker.

- **`docker compose up -d` must be running before any Rails command that touches the database** (`db:*`, `test`, `server`, `runner`, `console`). If Docker Desktop isn't running, start it first. A connection-refused error on port 5432 means the container is down.
- Databases: `blog_development`, `blog_test`. psql: `docker compose exec db psql -U postgres blog_development`
- `config/database.yml`: dev/test read `DATABASE_HOST`/`DATABASE_PORT`/`DATABASE_USERNAME`/`DATABASE_PASSWORD` (defaults match the container); production uses `DATABASE_URL` only (Neon in deployment). Single database in production: no separate Solid Cache/Queue/Cable databases.
- `db/seeds.rb` is idempotent (records are keyed by email / author+title / article+commenter+body) and aborts in production. Demo logins: `alice@`, `bob@`, `carol@example.com`, password `password123`.
- On a fresh database `db:migrate` loads `db/schema.rb` instead of running migrations, so keep `schema.rb` dumped from PostgreSQL (foreign keys are `bigint`).
- PostgreSQL rejects NUL bytes in strings, so `ApplicationController#reject_null_bytes` returns 400 for any param containing `\0`. Article pagination clamps `page` to `MAX_PAGE` so OFFSET can't overflow `bigint`.
- `Gemfile.lock` lists both `x64-mingw-ucrt` (local Windows) and `x86_64-linux` (CI and the production Docker image). Keep both when updating gems.

## Commands

On Windows run Rails as `ruby bin\rails ...` (PowerShell); the forms below are the POSIX equivalents.

- Start the database first: `docker compose up -d`
- Setup: `bin/setup` (`--skip-server` to skip starting it); server: `bin/dev` or `bin/rails server`
- Seed: `bin/rails db:seed` (prints the demo accounts)
- All tests: `bin/rails test` (CI uses `bin/rails db:test:prepare test`)
- Single file: `bin/rails test test/controllers/api/v1/articles_controller_test.rb`
- Single test: `bin/rails test test/models/article_test.rb:12` (line number) or `-n "/pattern/"`
- Lint: `bin/rubocop` (rubocop-rails-omakase style, e.g. spaces inside array brackets `[ a, b ]`, indented `private` methods)
- Security: `bin/brakeman --no-pager`, `bin/bundler-audit`
- Full local CI (setup, lint, audits, tests, seed replant): `bin/ci` — steps defined in `config/ci.rb`

Tests run in parallel only where `fork` exists (each worker gets its own `blog_test-N` database); on Windows they run serially. CI (`.github/workflows/ci.yml`) runs a `postgres:17` service container for the test job.

## Architecture

**Auth** (`ApplicationController`, `ApiToken`): `Authorization: Bearer <token>`. Tokens are random strings; only a SHA-256 `token_digest` is stored, with a 30-day TTL. The plaintext is only available on the object returned by `ApiToken.issue!`, and is returned to the client once via `UserSerializer.with_token` on signup/login. Logout destroys only the token used for that request. `current_user` never fails the request; controllers opt in with `before_action :authenticate_user!`.

**Visibility** (`Visible` concern, shared by `Article` and `Comment`): `status` is one of `public`/`private`/`archived`. `Article.visible_to(user)` = public articles plus all of the user's own. Rules enforced in controllers:
- Article lookups go through `visible_to`, so invisible articles return **404, not 403** (to avoid leaking ids). Comments controller scopes its parent article the same way.
- Article index excludes archived even for the author (authors can still fetch them by id); paginated with `page`/`per_page` (default 10, max 100) and a `meta` block.
- Only the author may update/destroy an article (`forbid!` → 403). Only the article's author sees non-public comments and may delete comments. Creating a comment requires login, but `commenter` is a free-text field, not a user association.

**Errors**: every error response has the shape `{ "errors": { field_or_base: [messages] } }`. Use the `ApplicationController` helpers: `render_errors`, `render_validation_errors(record)` (422 `:unprocessable_content`), `forbid!`; `RecordNotFound` → 404 and `ParameterMissing` → 400 are handled by `rescue_from`.

**Serialization**: plain modules in `app/serializers/` with `module_function def call(record)` returning hashes — no serializer gem. Tests assert the exact key set of responses, so update tests when adding fields.

**Tests**: Minitest with fixtures (`users(:alice)`, `users(:bob)`, `articles(:alice_private)`, etc.). Integration tests get `ApiTestHelpers` from `test/test_helper.rb`: `auth_headers(user_or_token)` issues a real token, `json` parses the response, `assert_unauthorized` checks a 401 plus the `WWW-Authenticate` header.
