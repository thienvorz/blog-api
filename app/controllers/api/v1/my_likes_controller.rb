module Api
  module V1
    # The current user's liked state for a set of articles. The SSR frontend
    # renders article lists as a guest (liked_by_me is false there), then asks
    # this once per page after login to fill in the hearts.
    # GET /me/article_states answers this and the bookmarked state at once.
    class MyLikesController < ApplicationController
      include ArticleIdsParam

      before_action :authenticate_user!

      # GET /api/v1/me/likes?article_ids=1,2,3
      # => { "liked_article_ids": [ 1, 3 ] }
      # Only ids of articles the user can currently see (same rule as show)
      # and has liked, in request order without duplicates. Unknown and
      # invisible ids are silently left out, never an error, so the answer
      # can't be used to probe for private articles.
      def index
        ids = article_ids_param
        render json: { liked_article_ids: ids.empty? ? [] : liked_visible_ids(ids) }
      end

      private
        # One query: the user's likes whose article is among the visible ones.
        def liked_visible_ids(ids)
          visible = Article.visible_to(current_user).where(id: ids).select(:id)
          liked = current_user.likes.where(article_id: visible).pluck(:article_id).to_set
          ids.select { |id| liked.include?(id) }
        end
    end
  end
end
