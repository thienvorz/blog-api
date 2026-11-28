module Api
  module V1
    class CommentsController < ApplicationController
      before_action :authenticate_user!, only: %i[create destroy]
      before_action :set_article

      # GET /api/v1/articles/:article_id/comments
      # The article's author sees every comment; everyone else sees public ones.
      def index
        comments = @article.authored_by?(current_user) ? @article.comments : @article.comments.publicly_visible
        # strict_loading: a lazy load here would be one query per comment (see
        # Article.with_serialized_associations).
        comments = comments.preload(user: { avatar_attachment: :blob }).strict_loading
        render json: { comments: comments.order(:created_at, :id).map { |comment| CommentSerializer.call(comment) } }
      end

      # POST /api/v1/articles/:article_id/comments
      # The comment belongs to the signed-in user; `commenter` (display name)
      # defaults to their username.
      def create
        comment = @article.comments.new(comment_params.merge(user: current_user))

        if comment.save
          render json: CommentSerializer.call(comment), status: :created
        else
          render_validation_errors(comment)
        end
      end

      # DELETE /api/v1/articles/:article_id/comments/:id
      def destroy
        comment = @article.comments.find_by_param!(params[:id])
        forbid!("Only the article's author can delete its comments") unless @article.authored_by?(current_user)

        comment.destroy!
        head :no_content
      end

      private
        def set_article
          @article = Article.visible_to(current_user).find_by_param!(params[:article_id])
        end

        def comment_params
          params.require(:comment).permit(:commenter, :body, :status)
        end
    end
  end
end
