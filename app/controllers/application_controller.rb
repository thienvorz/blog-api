class ApplicationController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods

  class Forbidden < StandardError; end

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

  private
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
end
