require "test_helper"
require Rails.root.join("db/migrate/20261127150003_change_articles_slug_null")

# The migration has already run against the test schema. These tests undo its
# NOT NULL inside the test transaction (PostgreSQL DDL is transactional, so it
# is rolled back), leave some slugs NULL as the previous app version would,
# and rerun #up.
class ChangeArticlesSlugNullTest < ActiveSupport::TestCase
  setup { ActiveRecord::Base.connection.change_column_null(:articles, :slug, true) }

  def migrate_up
    ActiveRecord::Migration.suppress_messages { ChangeArticlesSlugNull.new.up }
  end

  def slug_nullable?
    ActiveRecord::Base.connection.columns(:articles).find { |column| column.name == "slug" }.null
  end

  test "fills slugs the previous version left NULL, then adds NOT NULL" do
    article = articles(:alice_public)
    article.update_columns(title: "Đường đi của request", slug: nil)
    updated_at = article.reload.updated_at
    assert slug_nullable?

    migrate_up

    article.reload
    assert_equal "duong-di-cua-request", article.slug
    assert_equal updated_at, article.updated_at
    assert_not slug_nullable?
  end

  test "leaves existing slugs alone" do
    articles(:bob_public).update_columns(slug: "kept-as-is")

    migrate_up

    assert_equal "kept-as-is", articles(:bob_public).reload.slug
  end

  test "afterwards the database rejects a NULL slug" do
    migrate_up

    assert_raises(ActiveRecord::NotNullViolation) { articles(:alice_public).update_columns(slug: nil) }
  end
end
