module Api
  module V1
    # The current user's saved articles ("save for later"). Private: only the
    # user themselves can list them.
    class MyBookmarksController < ApplicationController
      include Paginatable

      before_action :authenticate_user!

      # GET /api/v1/me/bookmarks?page=1&per_page=10
      # => { "articles": [ list item + "bookmarked_at" ], "meta": { ... } }
      # Most recently saved first. Articles another author has since made
      # private or archived are left out (and not counted) until they are
      # public again; the user's own articles are always included.
      def index
        articles, meta = paginate(Article.bookmarked_by(current_user))

        render json: {
          articles: ArticleSerializer.bookmarked_list(articles.selecting_bookmarked_at.with_serialized_associations, current_user),
          meta: meta
        }
      end
    end
  end
end
