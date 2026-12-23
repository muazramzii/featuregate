module ApplicationCable
  # Live updates carry no data, only "reload this page". The page itself checks
  # access again. A connection still needs a signed-in user.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = env["warden"].user(:user) || reject_unauthorized_connection
    end
  end
end
