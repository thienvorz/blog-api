Rails.application.routes.draw do
  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      post "signup", to: "registrations#create"
      post "login", to: "sessions#create"
      delete "logout", to: "sessions#destroy"

      # The current user's own profile.
      resource :me, only: %i[show update], controller: "profiles"
      patch "me/password", to: "passwords#update", as: :me_password

      # Public profiles, looked up case-insensitively by username.
      get "users/:username", to: "users#show", as: :user

      resources :articles, only: %i[index show create update destroy] do
        resources :comments, only: %i[index create destroy]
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
