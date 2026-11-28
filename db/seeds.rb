# Demo data for local development. Idempotent: every record is looked up by a
# natural key and updated in place, so `bin/rails db:seed` can run any number
# of times without creating duplicates (and resets demo passwords).
#
# Run with: ruby bin\rails db:seed   (docker compose up -d must be running)

if Rails.env.production?
  abort "db/seeds.rb creates demo accounts with known passwords; refusing to run in production."
end

DEMO_PASSWORD = "password123".freeze

# email => username
USERS = { "alice@example.com" => "alice", "bob@example.com" => "bob", "carol@example.com" => "carol" }.freeze

# [author, title, status, body, created N days ago]
ARTICLES = [
  [ "alice@example.com", "Getting started with Rails 8", "public",
    "A quick tour of what is new in Rails 8: Solid Queue, Solid Cache and the built-in authentication generator.", 10 ],
  [ "alice@example.com", "Draft: PostgreSQL tips", "private",
    "Notes to self about indexes, EXPLAIN ANALYZE and why NUL bytes are not allowed in text columns.", 6 ],
  [ "alice@example.com", "My 2025 reading list", "archived",
    "An old list of books I meant to read last year. Kept for posterity, hidden from the index.", 30 ],
  [ "bob@example.com", "Building a Vue frontend for a Rails API", "public",
    "How the Vue app talks to /api/v1 with bearer tokens, and how to handle 401 responses gracefully.", 4 ],
  [ "bob@example.com", "Weekend project ideas", "private",
    "A private brainstorm: a recipe tracker, a habit logger, and a tiny link shortener.", 2 ],
  [ "carol@example.com", "Why I moved from SQLite to PostgreSQL", "public",
    "SQLite is great for prototypes, but a managed Postgres like Neon makes deploying containers simpler.", 1 ],
  [ "carol@example.com", "Conference talk proposal (rejected)", "archived",
    "The abstract for a talk that did not make the cut. Archived so it no longer shows up in listings.", 20 ]
].freeze

# [article title, commenter, status, body]
COMMENTS = [
  [ "Getting started with Rails 8", "Bob", "public", "Great overview, thanks!" ],
  [ "Getting started with Rails 8", "Carol", "public", "The Solid Queue section was really helpful." ],
  [ "Getting started with Rails 8", "Spammer", "private", "Buy cheap watches here." ],
  [ "Building a Vue frontend for a Rails API", "Alice", "public", "Do you store the token in localStorage?" ],
  [ "Building a Vue frontend for a Rails API", "Carol", "public", "Nice write-up, bookmarked." ],
  [ "Why I moved from SQLite to PostgreSQL", "Bob", "public", "Same experience here." ],
  [ "Why I moved from SQLite to PostgreSQL", "Alice", "private", "Let's chat about this offline." ]
].freeze

ActiveRecord::Base.transaction do
  users = USERS.to_h do |email, username|
    user = User.find_or_initialize_by(email: email)
    user.update!(username: username, password: DEMO_PASSWORD, password_confirmation: DEMO_PASSWORD,
                 email_verified_at: user.email_verified_at || Time.current)
    [ email, user ]
  end

  articles = ARTICLES.to_h do |email, title, status, body, days_ago|
    article = Article.find_or_initialize_by(user: users.fetch(email), title: title)
    article.created_at ||= days_ago.days.ago
    article.update!(status: status, body: body)
    [ title, article ]
  end

  # Comments by a demo user ("Bob" -> bob) are linked to them; others stay anonymous.
  users_by_username = users.values.index_by(&:username)
  COMMENTS.each do |title, commenter, status, body|
    articles.fetch(title).comments.find_or_initialize_by(commenter: commenter, body: body)
            .update!(status: status, user: users_by_username[commenter.downcase])
  end
end

puts "Seeded #{User.count} users, #{Article.count} articles, #{Comment.count} comments."
puts
puts "Log in with any of these accounts:"
USERS.each { |email, username| puts "  #{email.ljust(20)} username: #{username.ljust(6)} password: #{DEMO_PASSWORD}" }
