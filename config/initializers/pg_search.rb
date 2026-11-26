# pg_search wraps every search term in this function when a scope uses
# `ignoring: :accents`. It must be the same function articles.search_vector is
# generated with, so query terms and stored documents are unaccented the same
# way. See db/migrate/20261126130001_add_immutable_unaccent.rb for why it is a
# wrapper and not unaccent() itself.
PgSearch.unaccent_function = "public.immutable_unaccent"
