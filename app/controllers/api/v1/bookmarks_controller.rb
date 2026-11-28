module Api
  module V1
    # The current user's bookmark of one article. Both actions are idempotent,
    # like likes: clients simply send the state they want. Bookmarks are
    # private, so the response has no count.
    class BookmarksController < ApplicationController
      before_action :authenticate_user!
      before_action :set_article

      # POST /api/v1/articles/:article_id/bookmark
      # => { "bookmarked": true, "bookmarked_at": "..." }
      # bookmarked_at is when the article was first saved: saving it again
      # returns the original time.
      def create
        bookmark = Bookmark.bookmark!(current_user, @article)
        render json: { bookmarked: true, bookmarked_at: bookmark.created_at }
      end

      # DELETE /api/v1/articles/:article_id/bookmark
      # => { "bookmarked": false, "bookmarked_at": null }
      def destroy
        Bookmark.unbookmark!(current_user, @article)
        render json: { bookmarked: false, bookmarked_at: nil }
      end

      private
        # Same rule as ArticlesController#show: articles the caller may not
        # see are a 404, so bookmarking can't be used to probe for private
        # ids. That includes removing a bookmark of an article that has since
        # become private: the row stays, and the saved list hides it.
        def set_article
          @article = Article.visible_to(current_user).find_by_param!(params[:article_id])
        end
    end
  end
end
