# Step 2 of 3: data migration. Gives every article without a slug one made
# from its title by Slugger (lib/slugger.rb).
#
# Writes with update_all, so updated_at is untouched: the frontend shows an
# "edited" label when updated_at moves away from created_at.
class BackfillArticleSlugs < ActiveRecord::Migration[8.1]
  # Standalone model so this migration does not depend on app/models/article.rb,
  # whose validations and callbacks may change later.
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
  end

  def down
    # Nothing to undo: rolling back AddSlugToArticles drops the column.
  end
end
