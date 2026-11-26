module Api
  module V1
    # Public profiles. Never expose private data (email) here.
    class UsersController < ApplicationController
      include Paginatable

      # GET /api/v1/users/:username?page=1&per_page=10
      # The user's public articles only, even when they view their own profile.
      def show
        user = User.with_attached_avatar.find_by_username!(params[:username])
        scope = user.articles.publicly_visible.order(created_at: :desc, id: :desc)
        articles, meta = paginate(scope)

        render json: {
          user: UserSerializer.profile(user),
          articles: articles.with_attached_cover_image.map { |article| ArticleSerializer.list_item(article) },
          meta: meta
        }
      end
    end
  end
end
