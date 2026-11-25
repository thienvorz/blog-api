# Blog API

API-only Rails 8.1 app (Ruby 4.0) serving a JSON blog API under `/api/v1`:
users, bearer-token auth, articles and nested comments.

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

   | Email               | Password      |
   | ------------------- | ------------- |
   | `alice@example.com` | `password123` |
   | `bob@example.com`   | `password123` |
   | `carol@example.com` | `password123` |

4. **Run the server:**

   ```powershell
   ruby bin\rails server
   ```

   The API is then at `http://localhost:3000/api/v1`.

## Running the tests

```powershell
ruby bin\rails test
```

Tests use a separate `blog_test` database in the same container, so
`docker compose up -d` must be running first.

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

## Manual API testing

A Postman collection is in `postman/blog_api.postman_collection.json`.
