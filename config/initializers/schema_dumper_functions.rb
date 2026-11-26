# schema.rb has no DSL for SQL functions, so without this a fresh database
# (db:schema:load, db:test:prepare, CI) would fail to create
# articles.search_vector, whose generated expression calls
# public.immutable_unaccent(). This writes every plain function the app
# created itself (not ones owned by an extension) into schema.rb as an
# `execute`, after `enable_extension` and before the tables that use them.
#
# It hooks ActiveRecord's private SchemaDumper#types, which runs between
# extensions and tables; re-check it when upgrading Rails
# (test/db/schema_dump_test.rb fails if the function goes missing).
module SchemaDumperFunctions
  FUNCTIONS_SQL = <<~SQL
    SELECT p.oid::regprocedure::text AS signature, pg_get_functiondef(p.oid) AS definition
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname <> 'information_schema' AND n.nspname NOT LIKE 'pg\\_%'
      AND p.prokind = 'f'
      AND NOT EXISTS (
        SELECT 1 FROM pg_depend d
        WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
      )
    ORDER BY 1
  SQL

  private
    def types(stream)
      super
      functions = dumpable_functions
      return if functions.empty?

      stream.puts "  # Functions defined by migrations (see config/initializers/schema_dumper_functions.rb)."
      functions.each do |_signature, definition|
        stream.puts "  execute <<~'SQL'"
        definition.strip.each_line { |line| stream.puts "    #{line.rstrip}" }
        stream.puts "  SQL"
      end
      stream.puts
    end

    # pg_get_functiondef prints names relative to search_path. With an empty
    # one it schema-qualifies everything (public.unaccent, not unaccent), so the
    # dumped function stays pinned regardless of the loader's search_path. The
    # rollback (to a savepoint if already in a transaction) undoes the SET.
    def dumpable_functions
      rows = nil
      @connection.transaction(requires_new: true) do
        @connection.execute("SET LOCAL search_path TO ''")
        rows = @connection.select_rows(FUNCTIONS_SQL)
        raise ActiveRecord::Rollback
      end
      rows
    end
end

ActiveSupport.on_load(:active_record_postgresqladapter) do
  ActiveRecord::ConnectionAdapters::PostgreSQL::SchemaDumper.prepend(SchemaDumperFunctions)
end
