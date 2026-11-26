class ApplicationController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods

  class Forbidden < StandardError; end

  # Raised by #attachment_params for an image param that is not a file upload.
  class InvalidUpload < StandardError
    attr_reader :field

    def initialize(field)
      @field = field
      super("must be a file uploaded as multipart/form-data")
    end
  end

  # Unique indexes back up the uniqueness validations; two concurrent requests
  # can both pass validation, and the loser would otherwise get a 500.
  UNIQUE_INDEX_FIELDS = {
    "index_users_on_email" => :email,
    "index_users_on_lower_username" => :username
  }.freeze

  rescue_from ActiveRecord::RecordNotFound do |error|
    resource = error.model.presence&.underscore || "record"
    render_errors({ resource => [ "not found" ] }, status: :not_found)
  end

  rescue_from ActionController::ParameterMissing do |error|
    render_errors({ error.param => [ "is missing" ] }, status: :bad_request)
  end

  rescue_from Forbidden do |error|
    render_errors({ base: [ error.message ] }, status: :forbidden)
  end

  rescue_from InvalidUpload do |error|
    render_errors({ error.field => [ error.message ] }, status: :unprocessable_content)
  end

  rescue_from ActiveRecord::RecordNotUnique do |error|
    field = UNIQUE_INDEX_FIELDS.find { |index, _field| error.message.include?(index) }&.last
    raise error unless field

    render_errors({ field => [ "has already been taken" ] }, status: :unprocessable_content)
  end

  before_action :reject_null_bytes

  private
    # PostgreSQL text cannot store NUL bytes: the pg driver raises ArgumentError
    # ("string contains null byte"), which would surface as a 500. Reject such
    # input up front as a 400 naming the offending param.
    def reject_null_bytes
      key = find_null_byte_param(params.to_unsafe_h)
      render_errors({ key => [ "contains invalid characters" ] }, status: :bad_request) if key
    end

    # Returns the name of the innermost param whose value contains a NUL byte.
    def find_null_byte_param(value, key = "base")
      case value
      when String then key if value.include?("\0")
      when Hash then value.lazy.filter_map { |k, v| find_null_byte_param(v, k) }.first
      when Array then value.lazy.filter_map { |v| find_null_byte_param(v, key) }.first
      end
    end

    # Resolves the user from "Authorization: Bearer <token>" (memoized).
    # Never fails the request; use #authenticate_user! to require login.
    def current_api_token
      return @current_api_token if defined?(@current_api_token)

      @current_api_token = authenticate_with_http_token { |token, _options| ApiToken.authenticate(token) }
    end

    def current_user
      current_api_token&.user
    end

    def authenticate_user!
      return if current_user

      response.headers["WWW-Authenticate"] = %(Bearer realm="Application")
      render_errors({ base: [ "Authentication required: missing, invalid, or expired token" ] }, status: :unauthorized)
    end

    def forbid!(message = "You are not allowed to perform this action")
      raise Forbidden, message
    end

    def render_errors(errors, status:)
      render json: { errors: errors }, status: status
    end

    def render_validation_errors(record)
      render_errors(record.errors.to_hash, status: :unprocessable_content)
    end

    # Normalizes the image params (has_one_attached) in permitted +attrs+:
    # - a multipart file is kept, and validated by the model (ImageAttachment);
    # - nil or "" (e.g. an empty file input) means "leave the image unchanged";
    # - remove_<name>=true without a new file removes the current image;
    # - any other value raises InvalidUpload (422). In particular a string would
    #   be treated as a signed blob id, which would let a client attach a blob
    #   that belongs to someone else (signed ids appear in every image URL).
    def attachment_params(attrs, *names)
      names.each do |name|
        remove = ActiveModel::Type::Boolean.new.cast(attrs.delete("remove_#{name}"))

        case attrs[name]
        when ActionDispatch::Http::UploadedFile
          next
        when nil, ""
          attrs.delete(name)
          attrs[name] = nil if remove
        else
          raise InvalidUpload, name
        end
      end

      attrs
    end
end
