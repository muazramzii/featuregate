class CreateIdentityAndTenancy < ActiveRecord::Migration[8.1]
  ROLES = %w[owner admin developer qa release_manager viewer].freeze

  def change
    enable_extension "citext"

    create_table :users do |t|
      t.string :name, null: false, limit: 120
      t.citext :email, null: false
      t.string :encrypted_password, null: false
      t.string :reset_password_token
      t.datetime :reset_password_sent_at
      t.datetime :remember_created_at
      t.integer :failed_attempts, null: false, default: 0
      t.datetime :locked_at
      t.string :theme, null: false, default: "system"
      t.timestamps
    end
    add_index :users, :email, unique: true
    add_index :users, :reset_password_token, unique: true
    add_check_constraint :users, "theme IN ('system', 'light', 'dark')", name: "users_theme_check"

    create_table :organizations do |t|
      t.string :name, null: false, limit: 120
      t.string :slug, null: false, limit: 63
      t.jsonb :settings, null: false, default: {}
      t.timestamps
    end
    add_index :organizations, :slug, unique: true
    add_check_constraint :organizations, "slug ~ '^[a-z0-9][a-z0-9-]*$'", name: "organizations_slug_format"
    add_check_constraint :organizations, "jsonb_typeof(settings) = 'object'", name: "organizations_settings_object"

    create_table :memberships do |t|
      t.references :organization, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :user, null: false, foreign_key: { on_delete: :restrict }
      t.string :role, null: false
      t.timestamps
    end
    add_index :memberships, %i[organization_id user_id], unique: true
    add_check_constraint :memberships, role_check, name: "memberships_role_check"

    create_table :invitations do |t|
      t.references :organization, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :inviter, null: false, foreign_key: { to_table: :users, on_delete: :restrict }
      t.citext :email, null: false
      t.string :role, null: false
      t.string :token_digest, null: false
      t.datetime :expires_at, null: false
      t.datetime :accepted_at
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :invitations, :token_digest, unique: true
    add_index :invitations, %i[organization_id email], unique: true,
      where: "accepted_at IS NULL AND revoked_at IS NULL", name: "index_invitations_one_open_per_email"
    add_check_constraint :invitations, role_check, name: "invitations_role_check"
    add_check_constraint :invitations, "NOT (accepted_at IS NOT NULL AND revoked_at IS NOT NULL)",
      name: "invitations_single_outcome"
  end

  private

  def role_check
    "role IN (#{ROLES.map { |role| "'#{role}'" }.join(', ')})"
  end
end
