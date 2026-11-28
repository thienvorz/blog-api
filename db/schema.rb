# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_11_28_180002) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"
  enable_extension "unaccent"

  # Functions defined by migrations (see config/initializers/schema_dumper_functions.rb).
  execute <<~'SQL'
    CREATE OR REPLACE FUNCTION public.immutable_unaccent(text)
     RETURNS text
     LANGUAGE sql
     IMMUTABLE PARALLEL SAFE STRICT
    BEGIN ATOMIC
     SELECT public.unaccent('public.unaccent'::regdictionary, $1) AS unaccent;
    END
  SQL

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "articles", force: :cascade do |t|
    t.string "title"
    t.text "body"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "public", null: false
    t.bigint "user_id", null: false
    t.virtual "search_vector", type: :tsvector, as: "(setweight(to_tsvector('simple'::regconfig, immutable_unaccent((COALESCE(title, ''::character varying))::text)), 'A'::\"char\") || setweight(to_tsvector('simple'::regconfig, immutable_unaccent(COALESCE(body, ''::text))), 'B'::\"char\"))", stored: true
    t.integer "likes_count", default: 0, null: false
    t.integer "comments_count", default: 0, null: false
    t.string "slug", null: false
    t.index ["search_vector"], name: "index_articles_on_search_vector", using: :gin
    t.index ["user_id"], name: "index_articles_on_user_id"
  end

  create_table "bookmarks", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "article_id", null: false
    t.datetime "created_at", null: false
    t.index ["article_id"], name: "index_bookmarks_on_article_id"
    t.index ["user_id", "article_id"], name: "index_bookmarks_on_user_id_and_article_id", unique: true
    t.index ["user_id", "created_at", "id"], name: "index_bookmarks_on_user_id_and_created_at_and_id"
  end

  create_table "comments", force: :cascade do |t|
    t.string "commenter"
    t.text "body"
    t.bigint "article_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "public", null: false
    t.bigint "user_id"
    t.bigint "parent_id"
    t.bigint "reply_to_user_id"
    t.datetime "edited_at"
    t.datetime "deleted_at"
    t.index ["article_id"], name: "index_comments_on_article_id"
    t.index ["parent_id"], name: "index_comments_on_parent_id"
    t.index ["reply_to_user_id"], name: "index_comments_on_reply_to_user_id"
    t.index ["user_id"], name: "index_comments_on_user_id"
  end

  create_table "likes", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "article_id", null: false
    t.datetime "created_at", null: false
    t.index ["article_id"], name: "index_likes_on_article_id"
    t.index ["user_id", "article_id"], name: "index_likes_on_user_id_and_article_id", unique: true
  end

  create_table "refresh_tokens", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "token_digest", null: false
    t.uuid "family_id", null: false
    t.bigint "parent_id"
    t.datetime "expires_at", null: false
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_refresh_tokens_on_expires_at"
    t.index ["family_id"], name: "index_refresh_tokens_on_family_id"
    t.index ["parent_id"], name: "index_refresh_tokens_on_parent_id"
    t.index ["token_digest"], name: "index_refresh_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_refresh_tokens_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "username", null: false
    t.integer "token_version", default: 0, null: false
    t.datetime "email_verified_at"
    t.index "lower((username)::text)", name: "index_users_on_lower_username", unique: true
    t.index ["email"], name: "index_users_on_email", unique: true
    t.check_constraint "username::text ~ '^[A-Za-z0-9_]{3,30}$'::text", name: "users_username_format"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "articles", "users"
  add_foreign_key "bookmarks", "articles", on_delete: :cascade
  add_foreign_key "bookmarks", "users", on_delete: :cascade
  add_foreign_key "comments", "articles"
  add_foreign_key "comments", "comments", column: "parent_id", on_delete: :cascade
  add_foreign_key "comments", "users", column: "reply_to_user_id", on_delete: :nullify
  add_foreign_key "comments", "users", on_delete: :nullify
  add_foreign_key "likes", "articles", on_delete: :cascade
  add_foreign_key "likes", "users", on_delete: :cascade
  add_foreign_key "refresh_tokens", "refresh_tokens", column: "parent_id", on_delete: :nullify
  add_foreign_key "refresh_tokens", "users", on_delete: :cascade
end
