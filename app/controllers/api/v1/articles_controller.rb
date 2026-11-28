module Api
  module V1
    class ArticlesController < ApplicationController
      include Paginatable

      before_action :authenticate_user!, only: %i[create update destroy]
      # Only creating needs a verified email; editing and deleting don't.
      before_action :require_verified_email!, only: :create
      before_action :set_article, only: %i[update destroy]
      before_action :authorize_author!, only: %i[update destroy]

      # GET /api/v1/articles?page=1&per_page=10
      # GET /api/v1/articles?q=hoc+rails  (full-text search, see Article.search)
      # Archived articles are never listed (authors can still fetch them by id).
      # Without a (non-blank) q, newest first; with q, most relevant first and
      # meta.query echoes the normalized query.
      def index
        scope = Article.visible_to(current_user).not_archived
        query = Article.normalize_search_query(params[:q])
        # .search adds its own ORDER BY (rank, then newest), so only order here without q.
        scope = query ? scope.search(query) : scope.order(created_at: :desc, id: :desc)

        articles, meta = paginate(scope)
        meta[:query] = query if query

        render json: {
          articles: ArticleSerializer.list(articles.with_serialized_associations, current_user),
          meta: meta
        }
      end

      # GET /api/v1/articles/:id   (:id is "5" or "5-any-slug", see Article.find_by_param!)
      # The article, its author, avatar and cover in one query; liked_by_me in
      # a second (none for guests). Same visibility rule as set_article. A stale
      # slug is not an error and never redirects: the frontend compares it with
      # the article's current one.
      def show
        article = Article.visible_to(current_user).with_serialized_associations_joined.find_by_param!(params[:id])
        render json: ArticleSerializer.call(article, liked_by_me: Like.liked?(current_user, article))
      end

      # POST /api/v1/articles
      # JSON, or multipart/form-data to include article[cover_image].
      def create
        article = current_user.articles.new(article_params)

        if article.save
          # Nobody can have liked an article that didn't exist a moment ago.
          render json: ArticleSerializer.call(article, liked_by_me: false), status: :created, location: api_v1_article_url(article)
        else
          render_validation_errors(article)
        end
      end

      # PATCH/PUT /api/v1/articles/:id
      # article[cover_image] replaces the image; article[remove_cover_image]=true removes it.
      def update
        if @article.update(article_params)
          render json: ArticleSerializer.call(@article, liked_by_me: Like.liked?(current_user, @article))
        else
          render_validation_errors(@article)
        end
      end

      # DELETE /api/v1/articles/:id
      def destroy
        @article.destroy!
        head :no_content
      end

      private
        # Articles the caller may not see are reported as 404, not 403, so
        # private article ids are not leaked.
        def set_article
          @article = Article.visible_to(current_user).find_by_param!(params[:id])
        end

        def authorize_author!
          forbid!("Only the author can modify this article") unless @article.authored_by?(current_user)
        end

        def article_params
          attrs = params.require(:article).permit(:title, :body, :status, :cover_image, :remove_cover_image)
          attachment_params(attrs, :cover_image)
        end
    end
  end
end
