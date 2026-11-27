require "test_helper"
require Rails.root.join("db/migrate/20261127150002_backfill_article_slugs")

# The data migration has already run against the test schema, so these tests
# empty some slugs again and rerun its #up. The column is NOT NULL by now
# (ChangeArticlesSlugNull), so setup drops that first: PostgreSQL DDL is
# transactional, and the test transaction rolls it back.
class BackfillArticleSlugsTest < ActiveSupport::TestCase
  setup { ActiveRecord::Base.connection.change_column_null(:articles, :slug, true) }

  def run_backfill
    ActiveRecord::Migration.suppress_messages { BackfillArticleSlugs.new.up }
  end

  test "fills missing slugs from the titles without touching updated_at" do
    article = articles(:alice_public)
    article.update_columns(title: "Học Rails cơ bản", slug: nil)
    updated_at = article.reload.updated_at

    run_backfill

    article.reload
    assert_equal "hoc-rails-co-ban", article.slug
    assert_equal updated_at, article.updated_at
  end

  test "keeps slugs that are already there" do
    articles(:alice_public).update_columns(slug: nil)
    articles(:bob_public).update_columns(slug: "kept-as-is")

    run_backfill

    assert_equal "alice-public", articles(:alice_public).reload.slug
    assert_equal "kept-as-is", articles(:bob_public).reload.slug
  end

  test "an article without a usable title gets the default slug" do
    articles(:alice_public).update_columns(title: "🚀🔥", slug: nil)

    run_backfill

    assert_equal Slugger::DEFAULT, articles(:alice_public).reload.slug
  end
end
