# Precomputed full-text document for Article.search: title weighted A, body B,
# unaccented, with the "simple" configuration (lowercases, no stemming and no
# stop words, which suits Vietnamese and mixed-language text).
#
# A STORED generated column instead of a trigger: PostgreSQL recomputes it on
# every INSERT/UPDATE of the row, including insert_all, fixtures and raw SQL,
# so it can't drift from title/body; there is no trigger function to maintain;
# and schema.rb can describe it (t.virtual ... stored: true). A trigger is only
# needed when the value depends on non-IMMUTABLE functions or other tables,
# which immutable_unaccent() avoids.
class AddSearchVectorToArticles < ActiveRecord::Migration[8.1]
  def change
    add_column :articles, :search_vector, :virtual, type: :tsvector, stored: true, as: <<~SQL.squish
      setweight(to_tsvector('simple'::regconfig, public.immutable_unaccent(coalesce(title, ''))), 'A') ||
      setweight(to_tsvector('simple'::regconfig, public.immutable_unaccent(coalesce(body, ''))), 'B')
    SQL
    add_index :articles, :search_vector, using: :gin
  end
end
