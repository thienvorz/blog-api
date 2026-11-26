require "test_helper"

# articles.search_vector calls public.immutable_unaccent(), which schema.rb can
# only carry thanks to config/initializers/schema_dumper_functions.rb. Without
# it a fresh database (db:test:prepare, CI) fails to load the schema.
class SchemaDumpTest < ActiveSupport::TestCase
  def dumped_schema
    stream = StringIO.new
    ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, stream)
    stream.string
  end

  def assert_function_dumped_before_tables(schema, source)
    extension = schema.index(%(enable_extension "unaccent"))
    function = schema.index("CREATE OR REPLACE FUNCTION public.immutable_unaccent(text)")
    table = schema.index(%(create_table "articles"))

    assert extension, "#{source}: unaccent extension missing"
    assert function, "#{source}: immutable_unaccent function missing"
    assert_operator extension, :<, function, "#{source}: function must come after the extension"
    assert_operator function, :<, table, "#{source}: function must come before the tables"
    assert_includes schema, "IMMUTABLE"
    assert_includes schema, "public.unaccent('public.unaccent'::regdictionary, $1)", "#{source}: names must be schema-qualified"
  end

  test "the schema dump creates immutable_unaccent after the extension and before the tables" do
    assert_function_dumped_before_tables(dumped_schema, "dump")
  end

  test "the checked-in db/schema.rb includes the function" do
    assert_function_dumped_before_tables(Rails.root.join("db/schema.rb").read, "db/schema.rb")
  end

  test "dumping does not change the connection's search_path" do
    before = ActiveRecord::Base.connection.select_value("SHOW search_path")
    dumped_schema
    assert_equal before, ActiveRecord::Base.connection.select_value("SHOW search_path")
  end
end
