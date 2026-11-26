require "test_helper"

class ArticleTest < ActiveSupport::TestCase
  # Fixtures are inserted without callbacks, so their counter caches are
  # written by hand in articles.yml. This keeps them honest when fixtures change.
  test "fixture counter caches match the rows" do
    Article.find_each do |article|
      assert_equal Like.where(article: article).count, article.likes_count, "likes_count of #{article.title}"
      assert_equal Comment.publicly_visible.where(article: article).count, article.comments_count, "comments_count of #{article.title}"
    end
  end

  test "counters default to 0" do
    article = users(:alice).articles.create!(title: "New", body: "A brand new article.")

    assert_equal [ 0, 0 ], [ article.likes_count, article.comments_count ]
  end
end
