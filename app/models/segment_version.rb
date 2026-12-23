class SegmentVersion < ApplicationRecord
  include AppendOnly

  belongs_to :segment
  belongs_to :created_by, class_name: "User", optional: true
end
