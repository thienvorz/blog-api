# Step 3 of 3, shipped in a later deploy than steps 1-2 (README "Deploying to
# Render"): Render migrates while the previous version still serves, so NOT
# NULL can only come once the live code writes a slug on every save.
#
# Rows that are still NULL (articles the version before slugs created while
# the backfill deploy was switching over) are filled first, exactly as
# BackfillArticleSlugs does, so this can't fail on them. Normally none are left.
class ChangeArticlesSlugNull < ActiveRecord::Migration[8.1]
  # Standalone model so this migration does not depend on app/models/article.rb.
  class MigrationArticle < ActiveRecord::Base
    self.table_name = "articles"
  end

  def up
    MigrationArticle.reset_column_information

    MigrationArticle.where(slug: nil).in_batches(of: 500) do |batch|
      batch.pluck(:id, :title).each do |id, title|
        MigrationArticle.where(id: id).update_all(slug: Slugger.call(title))
      end
    end

    change_column_null :articles, :slug, false
  end

  def down
    change_column_null :articles, :slug, true
  end
end
