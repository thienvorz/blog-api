# Step 1 of 3: the column, nullable for now. BackfillArticleSlugs fills it;
# ChangeArticlesSlugNull, shipped in a later deploy, makes it NOT NULL.
#
# No index and no uniqueness: articles are found by the id in front of the
# slug ("5-hoc-rails-co-ban"), the slug itself is only for display.
class AddSlugToArticles < ActiveRecord::Migration[8.1]
  def change
    add_column :articles, :slug, :string
  end
end
