# Throwaway data for measuring SQL query counts on article lists (N+1 checks).
#
#   ruby bin\rails demo_articles:create   # idempotent: creates or resets the demo data
#   ruby bin\rails demo_articles:remove   # deletes the demo users, their articles and images
#
# Everything lives under DEMO_USER_COUNT dedicated users (emails
# nplus1-demo-N@example.test; .test is a reserved TLD) and their articles,
# titled "[N+1 demo] Article NN". No other records are created or changed, and
# removal only ever looks up those exact emails.
namespace :demo_articles do
  DEMO_USER_COUNT = 4
  DEMO_ARTICLE_COUNT = 20
  DEMO_TITLE_PREFIX = "[N+1 demo]".freeze
  DEMO_PASSWORD = "password123".freeze

  demo_emails = -> { (1..DEMO_USER_COUNT).map { |n| "nplus1-demo-#{n}@example.test" } }
  demo_image = ->(name) { { io: File.open(Rails.root.join("test/fixtures/files", name), "rb"), filename: name } }

  task guard: :environment do
    abort "demo_articles creates accounts with a known password; refusing to run in production." if Rails.env.production?
  end

  desc "Create (or reset) #{DEMO_ARTICLE_COUNT} '#{DEMO_TITLE_PREFIX}' articles with covers, by #{DEMO_USER_COUNT} demo users with avatars"
  task create: :guard do
    users = demo_emails.call.each_with_index.map do |email, index|
      User.find_or_initialize_by(email: email).tap do |user|
        user.username = "nplus1_demo_#{index + 1}"
        user.password = DEMO_PASSWORD
        user.avatar = demo_image.call("avatar.png") unless user.avatar.attached?
        user.save!
      end
    end

    now = Time.current
    (1..DEMO_ARTICLE_COUNT).each do |n|
      author = users[(n - 1) % users.size]
      article = author.articles.find_or_initialize_by(title: format("%s Article %02d", DEMO_TITLE_PREFIX, n))
      article.body = "Demo article **#{n}** for counting SQL queries on list endpoints. Safe to delete."
      article.status = "public"
      # Newest first in the index, so all of them land on page 1 with per_page=20.
      article.created_at = now - n.seconds
      article.cover_image = demo_image.call("cover.jpg") unless article.cover_image.attached?
      article.save!
    end

    puts "Demo data ready: #{DEMO_ARTICLE_COUNT} articles by #{users.map(&:username).join(', ')} (password #{DEMO_PASSWORD})."
  end

  desc "Delete the demo users, their articles and their uploaded images"
  task remove: :guard do
    users = User.where(email: demo_emails.call).to_a
    articles = Article.where(user: users).to_a

    # Purge files synchronously (dependent: :purge_later would leave it to a job).
    articles.each { |article| article.cover_image.purge }
    users.each { |user| user.avatar.purge }
    # Destroys their articles (and those articles' comments) and refresh tokens.
    users.each(&:destroy!)

    puts "Removed #{users.size} demo users and #{articles.size} articles."
  end
end
