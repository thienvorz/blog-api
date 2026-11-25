Rails.application.routes.draw do
  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      post "signup", to: "registrations#create"
      post "login", to: "sessions#create"
      delete "logout", to: "sessions#destroy"

      resources :articles, only: %i[index show create update destroy] do
        resources :comments, only: %i[index create destroy]
      end
    end
  end
end
