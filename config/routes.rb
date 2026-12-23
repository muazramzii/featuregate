Rails.application.routes.draw do
  get "health/live", to: "health#live"
  get "health/ready", to: "health#ready"

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      post "evaluate", to: "evaluations#create"
      post "evaluate/batch", to: "evaluations#batch"
      post "events", to: "events#create"
      post "outcomes", to: "outcomes#create"
    end
  end

  devise_for :users, path: "", controllers: { registrations: "users/registrations" }, skip: [ :registrations ],
    path_names: { sign_in: "sign-in", sign_out: "sign-out", password: "password" }
  devise_scope :user do
    get "sign-up", to: "users/registrations#new", as: :new_user_registration
    post "sign-up", to: "users/registrations#create", as: :user_registration
  end

  # The token travels as a parameter because request logs filter parameters but
  # print paths as they are.
  get "invitation", to: "invitation_acceptances#show", as: :invitation_acceptance
  post "invitation", to: "invitation_acceptances#create"

  resource :onboarding, only: %i[new create]
  resource :profile, only: %i[show update] do
    patch :password
    patch :theme, action: :update_theme
  end

  # Everything below belongs to one workspace. The workspace, project and
  # environment are always in the URL and never in the session, so two open tabs
  # can show different environments without affecting each other.
  scope "w/:org_slug" do
    get "/", to: "workspaces#show", as: :workspace

    resources :projects, param: :key, except: %i[show destroy] do
      member do
        post :archive
        post :restore
        post :environments, action: :add_environment
      end
    end
    resources :members, only: %i[index update destroy]
    resources :invitations, only: %i[create destroy]
    resource :settings, only: %i[show update] do
      post :purge_audit
    end
    resources :audit_events, only: :index, path: "audit-log"
    get "docs", to: "docs#show", as: :docs, defaults: { page: "quickstart" }
    get "docs/:page", to: "docs#show", as: :docs_page

    scope "p/:project_key/:env_key" do
      get "/", to: "overviews#show", as: :overview

      resources :flags, param: :key, except: :destroy do
        member do
          get :targeting
          patch :targeting, action: :update_targeting
          get :variations
          post :variations, action: :add_variation
          delete "variations/:variation_key", action: :remove_variation, as: :variation
          get :history
          get "history/:number", action: :version, as: :version
          get :analytics
          post :preview
          post :toggle
          post :kill
          post :rollback
          post :archive
          post :restore
        end
        resource :copy, only: %i[show create], controller: "flag_copies"
      end

      resources :segments, param: :key, except: :destroy do
        post :archive, on: :member
      end

      get "releases", to: "releases#index", as: :releases
      resources :change_requests, only: :show, path: "changes" do
        member do
          post :submit
          post :approve
          post :reject
          post :cancel
          post :apply
          post :preview
        end
      end
      resources :rollout_plans, only: %i[new create show], path: "rollouts" do
        member do
          post :approve
          post :reject
          post :cancel
          post :advance
          post :resume
        end
      end

      get "analytics", to: "analytics#show", as: :analytics
      resources :api_keys, only: %i[index new create], path: "api-keys" do
        member do
          post :rotate
          post :revoke
        end
      end
    end
  end

  root to: "home#show"
end
