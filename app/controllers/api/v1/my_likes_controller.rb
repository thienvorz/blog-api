module Api
  module V1
    # The current user's liked state for a set of articles. The SSR frontend
    # renders article lists as a guest (liked_by_me is false there), then asks
    # this once per page after login to fill in the hearts.
    class MyLikesController < ApplicationController
      MAX_ARTICLE_IDS = 100
      # Positive integers up to 19 digits (bigint). Values above the bigint
      # maximum are valid syntax; they simply match no article.
      ARTICLE_ID_FORMAT = /\A[1-9][0-9]{0,18}\z/

      class InvalidArticleIds < StandardError; end

      rescue_from InvalidArticleIds do |error|
        render_errors({ article_ids: [ error.message ] }, status: :bad_request)
      end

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
        # Comma-separated ids; blanks around commas are ignored. A missing
        # param is a 400 (ParameterMissing); an empty one means no ids.
        def article_ids_param
          raw = params.fetch(:article_ids)
          raise InvalidArticleIds, "must be a comma-separated list of article ids" unless raw.is_a?(String)

          ids = raw.split(",").map(&:strip).reject(&:empty?).uniq
          raise InvalidArticleIds, "must be a comma-separated list of article ids" unless ids.all? { |id| ARTICLE_ID_FORMAT.match?(id) }
          raise InvalidArticleIds, "must contain at most #{MAX_ARTICLE_IDS} ids" if ids.size > MAX_ARTICLE_IDS

          ids.map(&:to_i)
        end

        # One query: the user's likes whose article is among the visible ones.
        def liked_visible_ids(ids)
          visible = Article.visible_to(current_user).where(id: ids).select(:id)
          liked = current_user.likes.where(article_id: visible).pluck(:article_id).to_set
          ids.select { |id| liked.include?(id) }
        end
    end
  end
end
