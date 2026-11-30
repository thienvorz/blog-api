Rails.application.routes.draw do
  # Health check for the host (Render's healthCheckPath). 200 once the app has
  # booted, 500 otherwise; it does not touch the database, so a suspended Neon
  # compute never fails it. Silenced in the production log
  # (config.silence_healthcheck_path).
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      # Login and signup return an access token and set the refresh-token
      # cookie, which the browser sends only to /api/v1/auth/* (its Path).
      post "signup", to: "registrations#create"
      post "login", to: "sessions#create"
      scope "auth", as: :auth do
        post "refresh", to: "sessions#refresh"
        delete "logout", to: "sessions#destroy"
        delete "sessions", to: "sessions#destroy_all" # log out everywhere
      end

      # Forgotten password: request an emailed link, then set a new password
      # with its token. No login needed.
      scope "password", as: :password do
        post "forgot", to: "password_resets#create"
        post "reset", to: "password_resets#update"
      end

      # Email verification: the emailed link's token (no login needed), and
      # sending that email again (the current user).
      post "email/verify", to: "email_verifications#verify", as: :email_verify
      post "me/email_verification", to: "email_verifications#create", as: :me_email_verification

      # The current user's own profile.
      resource :me, only: %i[show update], controller: "profiles"
      patch "me/password", to: "passwords#update", as: :me_password
      # Which of the given articles the current user has liked (?article_ids=1,2,3).
      get "me/likes", to: "my_likes#index", as: :me_likes
      # The current user's saved articles, newest saved first (paginated).
      get "me/bookmarks", to: "my_bookmarks#index", as: :me_bookmarks
      # Liked and bookmarked state of the given articles in one request
      # (?article_ids=1,2,3), for pages rendered as a guest.
      get "me/article_states", to: "my_article_states#index", as: :me_article_states

      # Public profiles, looked up case-insensitively by username.
      get "users/:username", to: "users#show", as: :user

      # Images for article bodies, uploaded before the article is saved;
      # returns the URL to put in the Markdown (see BodyImage).
      post "article_images", to: "article_images#create", as: :article_images

      resources :articles, only: %i[index show create update destroy] do
        resources :comments, only: %i[index create update destroy]
        # Singular: each user has at most one like per article, so the URL
        # needs no like id. POST likes, DELETE unlikes; both are idempotent.
        resource :like, only: %i[create destroy]
        # Private "save for later", same shape: POST saves, DELETE removes.
        resource :bookmark, only: %i[create destroy]
      end
    end
  end

  # Active Storage, read-only. The engine's own routes are disabled
  # (config.active_storage.draw_routes = false) because they include an
  # unauthenticated direct-upload endpoint; uploads go through the API instead.
  # Files are streamed through Rails ("proxy" mode), so image URLs are
  # same-origin relative paths such as /rails/active_storage/representations/proxy/...
  # (built by app/serializers/image_urls.rb). Only variants are linked, never
  # originals. In production the Cloudflare Worker must forward
  # /rails/active_storage/* to Rails.
  scope ActiveStorage.routes_prefix do
    get "/representations/proxy/:signed_blob_id/:variation_key/*filename" => "active_storage/representations/proxy#show",
        as: :rails_blob_representation_proxy
  end
end
