module Api
  module V1
    class ArticlesController < ApplicationController
      DEFAULT_PER_PAGE = 10
      MAX_PER_PAGE = 100
      # Keeps OFFSET within PostgreSQL's bigint range; a larger offset raises
      # PG::NumericValueOutOfRange (a 500) instead of returning an empty page.
      MAX_PAGE = 1_000_000

      before_action :authenticate_user!, only: %i[create update destroy]
      before_action :set_article, only: %i[show update destroy]
      before_action :authorize_author!, only: %i[update destroy]

      # GET /api/v1/articles?page=1&per_page=10
      # Archived articles are never listed (authors can still fetch them by id).
      def index
        scope = Article.visible_to(current_user).not_archived
        total_count = scope.count
        page, per_page = pagination_params
        articles = scope.order(created_at: :desc, id: :desc).offset((page - 1) * per_page).limit(per_page)

        render json: {
          articles: articles.with_serialized_associations.map { |article| ArticleSerializer.call(article) },
          meta: {
            page: page,
            per_page: per_page,
            total_count: total_count,
            total_pages: (total_count.to_f / per_page).ceil
          }
        }
      end

      # GET /api/v1/articles/:id
      def show
        render json: ArticleSerializer.call(@article)
      end

      # POST /api/v1/articles
      # JSON, or multipart/form-data to include article[cover_image].
      def create
        article = current_user.articles.new(article_params)

        if article.save
          render json: ArticleSerializer.call(article), status: :created, location: api_v1_article_url(article)
        else
          render_validation_errors(article)
        end
      end

      # PATCH/PUT /api/v1/articles/:id
      # article[cover_image] replaces the image; article[remove_cover_image]=true removes it.
      def update
        if @article.update(article_params)
          render json: ArticleSerializer.call(@article)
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
          @article = Article.visible_to(current_user).find(params[:id])
        end

        def authorize_author!
          forbid!("Only the author can modify this article") unless @article.authored_by?(current_user)
        end

        def article_params
          attrs = params.require(:article).permit(:title, :body, :status, :cover_image, :remove_cover_image)
          attachment_params(attrs, :cover_image)
        end

        def pagination_params
          page = params[:page].to_i
          page = page.clamp(1, MAX_PAGE)
          per_page = params[:per_page].to_i
          per_page = DEFAULT_PER_PAGE if per_page < 1
          [ page, [ per_page, MAX_PER_PAGE ].min ]
        end
    end
  end
end
