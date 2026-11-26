require "test_helper"

class ArticleSearchTest < ActiveSupport::TestCase
  setup do
    @alice = users(:alice)
  end

  def search_vector(article)
    Article.where(id: article.id).pick(Arel.sql("search_vector::text"))
  end

  test "normalize_search_query trims, collapses whitespace and caps the length" do
    assert_equal "học rails", Article.normalize_search_query("  học 　  rails\n")
    assert_equal "a" * 100, Article.normalize_search_query("a" * 101)
    assert_equal ("abc " * 25).rstrip, Article.normalize_search_query("abc " * 30) # cut lands on a space
    assert_equal 100, Article.normalize_search_query("ọ" * 200).length # characters, not bytes
  end

  test "normalize_search_query returns nil for blank or non-string input" do
    [ nil, "", "   ", "　", 42, [ "rails" ], { "a" => "rails" } ].each do |raw|
      assert_nil Article.normalize_search_query(raw), "raw=#{raw.inspect}"
    end
  end

  test "search_vector is generated, unaccented, lowercased and weighted (title A, body B)" do
    article = @alice.articles.create!(title: "Học Rails", body: "Đà Nẵng, PostgreSQL.")

    assert_equal "'da':3B 'hoc':1A 'nang':4B 'postgresql':5B 'rails':2A", search_vector(article)
  end

  test "search_vector follows updates, including ones that skip callbacks" do
    article = @alice.articles.create!(title: "Học Rails", body: "Nội dung bài viết.")

    article.update!(title: "Học Ruby")
    assert_equal [ article.id ], Article.search("ruby").ids
    assert_empty Article.search("rails").ids

    Article.where(id: article.id).update_all(title: "Học Python")
    assert_equal [ article.id ], Article.search("python").ids
  end

  test "fixture articles get a search_vector too" do
    assert_equal Article.count, Article.where.not(search_vector: nil).count
    assert_includes Article.search("alice private").ids, articles(:alice_private).id
  end

  test "search_vector is never loaded, written or serialized" do
    assert_not_includes Article.column_names, "search_vector"
    assert_not_includes Article.all.to_sql, "search_vector"
    assert_not articles(:alice_public).has_attribute?(:search_vector)
  end

  test "search reads the stored column and never builds a tsvector per row" do
    sql = Article.search("hoc rails").to_sql

    assert_includes sql, %("articles"."search_vector")
    assert_not_includes sql, "to_tsvector"
    assert_includes sql, "public.immutable_unaccent("
  end

  # The tiny test table would otherwise be scanned sequentially (or via the
  # primary key with a filter). GIN is only reachable through bitmap scans, so
  # turning off the other two makes the plan show whether the condition is
  # indexable at all.
  test "search can use the GIN index" do
    sql = Article.search("rai").to_sql
    plan = Article.transaction do
      Article.connection.execute("SET LOCAL enable_seqscan = off")
      Article.connection.execute("SET LOCAL enable_indexscan = off")
      Article.connection.select_values("EXPLAIN #{sql}").join("\n")
    end

    assert_includes plan, "index_articles_on_search_vector"
  end

  test "immutable_unaccent is IMMUTABLE and does not depend on search_path" do
    assert_equal "i", Article.connection.select_value("SELECT provolatile FROM pg_proc WHERE proname = 'immutable_unaccent'")

    result = Article.transaction do
      Article.connection.execute("SET LOCAL search_path TO ''")
      Article.connection.select_value("SELECT public.immutable_unaccent('Học ở Đà Nẵng')")
    end
    assert_equal "Hoc o Da Nang", result
  end
end
