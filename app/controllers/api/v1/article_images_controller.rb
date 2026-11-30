module Api
  module V1
    # POST /api/v1/article_images  (multipart/form-data, field "image")
    #
    # Uploads an image for an article body, before the article is saved.
    # Returns 201 { url }: a relative, stable proxy URL for the Markdown
    # ("![alt](url)"). The blob stays unattached until an article whose body
    # contains the URL is saved by the same user (see BodyImage).
    class ArticleImagesController < ApplicationController
      include RateLimited

      before_action :authenticate_user!
      # Uploading is creating content, like creating an article.
      before_action :require_verified_email!
      # After authenticate_user!, so current_user is known. Unused uploads are
      # never cleaned up yet, so this bounds what one account can store.
      limit_rate to: 60, within: 1.hour, by: -> { current_user.id }, name: "article-images-user"

      def create
        file = params.require(:image)
        # A string would not be a file; see ApplicationController#attachment_params.
        raise InvalidUpload, :image unless file.is_a?(ActionDispatch::Http::UploadedFile)

        content_type, messages = ImageAttachment.check_upload(read_signature(file), file.size)
        return render_errors({ image: messages }, status: :unprocessable_content) if messages.any?

        blob = BodyImage.upload!(file, content_type: content_type, user: current_user)
        render json: { url: BodyImage.url(blob) }, status: :created
      end

      private
        def read_signature(file)
          file.rewind
          file.read(ImageAttachment::SIGNATURE_LENGTH).tap { file.rewind }
        end
    end
  end
end
