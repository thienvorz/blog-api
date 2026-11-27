module Api
  module V1
    # Public profiles. Never expose private data (email) here.
    class UsersController < ApplicationController
      include Paginatable

      # GET /api/v1/users/:username?page=1&per_page=10
      # The user's public articles only, even when they view their own profile.
      def show
        user = User.preload(avatar_attachment: :blob).find_by_username!(params[:username])
        scope = user.articles.publicly_visible.order(created_at: :desc, id: :desc)
        articles, meta = paginate(scope)

        render json: {
          user: UserSerializer.profile(user),
          # Every article's `user` is this user (set by inverse_of when loading
          # user.articles), so preloading the author costs no query here.
          articles: ArticleSerializer.list(articles.with_serialized_associations, current_user),
          meta: meta
        }
      end
    end
  end
end
