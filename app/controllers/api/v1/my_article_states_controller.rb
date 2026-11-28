module Api
  module V1
    # The current user's liked and bookmarked state for a set of articles, in
    # one request. The SSR frontend renders pages as a guest, then asks this
    # once per page after login to fill in the hearts and bookmark icons.
    class MyArticleStatesController < ApplicationController
      include ArticleIdsParam

      before_action :authenticate_user!

      # GET /api/v1/me/article_states?article_ids=1,2,3
      # => { "liked_article_ids": [ 1, 3 ], "bookmarked_article_ids": [ 3 ] }
      # The same rules as GET /me/likes for both lists: only articles the user
      # can currently see, in request order without duplicates. Unknown and
      # invisible ids are silently left out, never an error, so the answer
      # can't be used to probe for private articles (nor for a bookmark of an
      # article that has since become private).
      def index
        ids = article_ids_param
        states = ids.empty? ? {} : visible_states(ids)

        render json: {
          liked_article_ids: ids.select { |id| states.dig(id, :liked) },
          bookmarked_article_ids: ids.select { |id| states.dig(id, :bookmarked) }
        }
      end

      private
        # One query: each visible article among +ids+ with two EXISTS
        # subqueries, answered from the unique [user_id, article_id] indexes
        # of likes and bookmarks. Returns { id => { liked:, bookmarked: } }.
        def visible_states(ids)
          Article.visible_to(current_user).where(id: ids)
            .pluck(:id, exists_for(Like), exists_for(Bookmark))
            .to_h { |id, liked, bookmarked| [ id, { liked: liked, bookmarked: bookmarked } ] }
        end

        # EXISTS (SELECT 1 FROM <model's table> WHERE user_id = <current
        # user> AND article_id = articles.id)
        def exists_for(model)
          model.where(user_id: current_user.id)
            .where(model.arel_table[:article_id].eq(Article.arel_table[:id]))
            .select(1).arel.exists
        end
    end
  end
end
