# Rows created before the status column existed have status = NULL, which
# fails the Visible inclusion validation and is excluded by SQL filters such as
# `status != 'archived'`. Backfill them as "public" and default new rows to it.
class DefaultStatusToPublic < ActiveRecord::Migration[8.1]
  TABLES = %i[articles comments].freeze

  def up
    TABLES.each do |table|
      execute "UPDATE #{table} SET status = 'public' WHERE status IS NULL"
      change_column_default table, :status, from: nil, to: "public"
      change_column_null table, :status, false
    end
  end

  def down
    TABLES.each do |table|
      change_column_null table, :status, true
      change_column_default table, :status, from: "public", to: nil
    end
  end
end
