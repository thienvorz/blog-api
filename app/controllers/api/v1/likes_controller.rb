module Api
  module V1
    # The current user's like of one article. Both actions are idempotent:
    # liking an already-liked article or unliking a non-liked one is not an
    # error, so clients can simply send the state they want.
    class LikesController < ApplicationController
      before_action :authenticate_user!
      before_action :set_article

      # POST /api/v1/articles/:article_id/like
      def create
        Like.like!(current_user, @article)
        render_like_state(liked: true)
      end

      # DELETE /api/v1/articles/:article_id/like
      def destroy
        Like.unlike!(current_user, @article)
        render_like_state(liked: false)
      end

      private
        # Same rule as ArticlesController#show: articles the caller may not
        # see are a 404, so liking can't be used to probe for private ids.
        def set_article
          @article = Article.visible_to(current_user).find_by_param!(params[:article_id])
        end

        # { liked, likes_count }. The counter is read back from the database
        # (one indexed lookup, not a COUNT) rather than taken from @article,
        # whose copy was loaded before this request's change and misses any
        # concurrent ones.
        def render_like_state(liked:)
          render json: { liked: liked, likes_count: Article.where(id: @article.id).pick(:likes_count) }
        end
    end
  end
end
