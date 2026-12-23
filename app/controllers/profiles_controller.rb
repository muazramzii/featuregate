class ProfilesController < ApplicationController
  layout "auth"
  before_action :authenticate_user!

  def show; end

  def update
    if current_user.update(params.expect(user: %i[name theme]))
      redirect_to profile_path, notice: "Profile saved."
    else
      render :show, status: :unprocessable_content
    end
  end

  def password
    if current_user.update_with_password(params.expect(user: %i[current_password password password_confirmation]))
      bypass_sign_in(current_user)
      redirect_to profile_path, notice: "Password changed."
    else
      render :show, status: :unprocessable_content
    end
  end

  def update_theme
    choice = params[:theme].to_s
    return head(:unprocessable_content) if User::THEMES.exclude?(choice)

    current_user.update!(theme: choice)
    head :no_content
  end
end
