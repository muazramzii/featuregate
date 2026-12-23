FactoryBot.define do
  factory :user do
    sequence(:name) { |n| "Test Person #{n}" }
    sequence(:email) { |n| "person#{n}@example.test" }
    password { "correct-horse-battery" }
  end
end
