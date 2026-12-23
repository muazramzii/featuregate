class MetricReceipt < ApplicationRecord
  LIFETIME = 24.hours

  belongs_to :environment
end
