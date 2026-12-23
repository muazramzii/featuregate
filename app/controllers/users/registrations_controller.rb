module Users
  class RegistrationsController < Devise::RegistrationsController
    layout "auth"

    private

    def sign_up_params = params.expect(user: %i[name email password password_confirmation])

    def after_sign_up_path_for(resource) = stored_location_for(resource) || new_onboarding_path
  end
end
