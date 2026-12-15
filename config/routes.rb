require "sidekiq/web"
Rails.application.routes.draw do
  # Health check for the compose healthcheck and monitoring: 200 when the app boots.
  get "up" => "rails/health#show", as: :rails_health_check

  mount Decidim::Core::Engine => '/'
  authenticate :user, ->(u) { u.admin? } do
    mount Sidekiq::Web => "/sidekiq"
  end
end
