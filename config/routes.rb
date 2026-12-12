require "sidekiq/web"
Rails.application.routes.draw do
  resources :vehicles
  resources :bank_accounts
  resources :funds
  resources :api_tokens, only: [ :index, :create, :destroy ]

  post "/mcp", to: "mcp#handle"
  get "/mcp", to: "mcp#method_not_allowed"
  delete "/mcp", to: "mcp#method_not_allowed"
  resources :expenses do
    member do
      get :download_invoice_pdf
    end
  end
  resources :notes
  root to: "reimboursements#index"
  resources :reimboursements, path: "reimbursement" do
    resources :notes, only: [ :create, :destroy ]
    member do
      get :approve_expenses
      patch :approve_expense
      patch :deny_expense
      patch :approve_reimboursement
      get :download_pdf
      patch :submit
    end
  end
  get "reimbursements", to: redirect("/reimbursement")
  get "reimbursements/:id", to: redirect("/reimbursement/%{id}")
  get "reimbursements/:id/:action", to: redirect("/reimbursement/%{id}/%{action}")

  devise_for :users, controllers: {
    registrations: "users/registrations"
  }
  devise_scope :user do
    patch "users/dismiss_whats_new", to: "users/registrations#dismiss_whats_new", as: :dismiss_whats_new
  end


  # Admin routes
  namespace :admin do
    resources :users, except: [ :new, :create ] do
      member do
        patch :deactivate
        patch :activate
      end
    end

    resources :payments do
      member do
        patch :mark_as_paid
        patch :revert_to_created
        patch :retry
        get :export_flow
      end
    end
  end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check
  # Render dynamic PWA files from app/views/pwa/*
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest

  # mount Sidekiq::Web, at: "/sidekiq"
  # Defines the root path route ("/")
  # root "posts#index"
  #
  mount RailsPulse::Engine => "/performance"
end
