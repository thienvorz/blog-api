# Accent-insensitive search for Vietnamese ("hoc" matches "Học", "da nang"
# matches "Đà Nẵng").
#
# unaccent() itself is only STABLE, not IMMUTABLE: the one-argument form finds
# its dictionary through search_path, so the same input can give a different
# result in a session with another search_path. PostgreSQL only allows
# IMMUTABLE functions in generated columns and index expressions, so the
# articles.search_vector column can't call it directly.
#
# immutable_unaccent() pins both the function and the dictionary to the public
# schema, which removes the search_path dependency, so declaring it IMMUTABLE
# is honest. The one remaining way its output can change is an edit to the
# unaccent.rules file (e.g. a PostgreSQL major upgrade); after that, rebuild
# stored vectors with `UPDATE articles SET title = title`.
#
# The SQL-standard body (BEGIN ATOMIC) is parsed when the function is created,
# so the reference to unaccent is resolved once and recorded as a dependency
# (DROP EXTENSION unaccent fails instead of silently breaking search).
#
# schema.rb can't express functions; config/initializers/schema_dumper_functions.rb
# dumps it there as an `execute`, so db:schema:load and db:test:prepare work.
class AddImmutableUnaccent < ActiveRecord::Migration[8.1]
  def up
    enable_extension "unaccent"

    execute <<~SQL
      CREATE FUNCTION public.immutable_unaccent(text) RETURNS text
        LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
      BEGIN ATOMIC
        SELECT public.unaccent('public.unaccent'::regdictionary, $1);
      END
    SQL
  end

  def down
    execute "DROP FUNCTION public.immutable_unaccent(text)"
    disable_extension "unaccent"
  end
end
