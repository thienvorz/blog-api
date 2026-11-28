# The `article_ids=1,2,3` param of the per-page state endpoints (/me/likes,
# /me/article_states): the SSR frontend renders lists as a guest and asks
# once per page, after login, for the signed-in user's state.
module ArticleIdsParam
  extend ActiveSupport::Concern

  MAX_ARTICLE_IDS = 100
  # Positive integers up to 19 digits (bigint). Values above the bigint
  # maximum are valid syntax; they simply match no article.
  ARTICLE_ID_FORMAT = /\A[1-9][0-9]{0,18}\z/

  class InvalidArticleIds < StandardError; end

  included do
    rescue_from InvalidArticleIds do |error|
      render_errors({ article_ids: [ error.message ] }, status: :bad_request)
    end
  end

  private
    # Comma-separated ids, as Integers in request order without duplicates;
    # blanks around commas are ignored. A missing param is a 400
    # (ParameterMissing); an empty one means no ids. Anything malformed, or
    # more than MAX_ARTICLE_IDS distinct ids, is a 400 (InvalidArticleIds).
    def article_ids_param
      raw = params.fetch(:article_ids)
      raise InvalidArticleIds, "must be a comma-separated list of article ids" unless raw.is_a?(String)

      ids = raw.split(",").map(&:strip).reject(&:empty?).uniq
      raise InvalidArticleIds, "must be a comma-separated list of article ids" unless ids.all? { |id| ARTICLE_ID_FORMAT.match?(id) }
      raise InvalidArticleIds, "must contain at most #{MAX_ARTICLE_IDS} ids" if ids.size > MAX_ARTICLE_IDS

      ids.map(&:to_i)
    end
end
