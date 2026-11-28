module Api
  module V1
    class CommentsController < ApplicationController
      before_action :authenticate_user!, only: %i[create update destroy]
      before_action :set_article
      # After set_article, so an article the user can't see stays a 404.
      # Only creating (replies too) needs a verified email.
      before_action :require_verified_email!, only: :create

      # GET /api/v1/articles/:article_id/comments
      # Top-level comments, each with its replies nested, both oldest first.
      # The article's author sees every comment; everyone else sees public ones.
      # One query loads the whole tree (top-level comments and replies alike),
      # grouped here, so the count doesn't grow with the number of threads.
      def index
        # strict_loading: a lazy load here would be one query per comment (see
        # Article.with_serialized_associations).
        comments = visible_comments.preload(:reply_to_user, user: { avatar_attachment: :blob })
                                   .strict_loading.order(:created_at, :id).to_a
        replies = comments.select(&:parent_id).group_by(&:parent_id)

        # A reply whose parent isn't listed is never shown on its own. A
        # deleted placeholder is shown only while it has visible replies.
        threads = comments.reject(&:parent_id).filter_map do |comment|
          thread_replies = replies.fetch(comment.id, [])
          CommentSerializer.thread(comment, thread_replies) unless comment.deleted? && thread_replies.empty?
        end

        render json: { comments: threads }
      end

      # POST /api/v1/articles/:article_id/comments
      # The comment belongs to the signed-in user; `commenter` (display name)
      # defaults to their username. With `parent_id` it is a reply: the parent
      # must be a comment the user can see on this article (else 404), and a
      # reply to a reply joins that reply's thread (see Comment).
      def create
        attrs = comment_params
        parent_id = attrs.delete(:parent_id)
        parent = visible_comments.find_by_param!(parent_id) unless parent_id.nil?
        comment = @article.comments.new(attrs.merge(user: current_user, parent: parent))

        if comment.save
          render json: CommentSerializer.call(comment), status: :created
        else
          render_validation_errors(comment)
        end
      end

      # PATCH/PUT /api/v1/articles/:article_id/comments/:id
      # By the comment's author only. Changes the body and nothing else
      # (status, parent_id and commenter are ignored); sets edited_at when the
      # text changes. A deleted placeholder is a 422.
      def update
        comment = @article.comments.find_by_param!(params[:id])
        forbid!("Only the comment's author can edit it") unless comment.authored_by?(current_user)

        if comment.edit(params.require(:comment).permit(:body)[:body])
          render json: CommentSerializer.call(comment)
        else
          render_validation_errors(comment)
        end
      end

      # DELETE /api/v1/articles/:article_id/comments/:id
      # By the comment's author or the article's author. A comment with
      # replies stays as a placeholder (body cleared); see Comment#remove!.
      def destroy
        comment = @article.comments.find_by_param!(params[:id])
        unless comment.authored_by?(current_user) || @article.authored_by?(current_user)
          forbid!("Only the comment's author or the article's author can delete it")
        end

        comment.remove!
        head :no_content
      end

      private
        def set_article
          @article = Article.visible_to(current_user).find_by_param!(params[:article_id])
        end

        # The article's author sees every comment; everyone else public ones.
        def visible_comments
          @article.authored_by?(current_user) ? @article.comments : @article.comments.publicly_visible
        end

        def comment_params
          params.require(:comment).permit(:commenter, :body, :status, :parent_id)
        end
    end
  end
end
