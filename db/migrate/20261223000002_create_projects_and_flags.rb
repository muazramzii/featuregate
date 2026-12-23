class CreateProjectsAndFlags < ActiveRecord::Migration[8.1]
  KEY_FORMAT = "~ '^[a-z0-9][a-z0-9._-]*$'".freeze

  def change
    create_table :projects do |t|
      t.references :organization, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.string :name, null: false, limit: 120
      t.string :key, null: false, limit: 64
      t.text :description, null: false, default: ""
      t.datetime :archived_at
      t.timestamps
    end
    add_index :projects, %i[organization_id key], unique: true
    add_check_constraint :projects, "key #{KEY_FORMAT}", name: "projects_key_format"

    create_table :environments do |t|
      t.references :project, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.string :key, null: false, limit: 64
      t.string :name, null: false, limit: 120
      t.string :kind, null: false
      t.boolean :production, null: false, default: false
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :environments, %i[project_id key], unique: true
    # Targets for the composite foreign keys that pin a config to a single project.
    add_index :environments, %i[id project_id], unique: true
    add_check_constraint :environments, "key #{KEY_FORMAT}", name: "environments_key_format"
    add_check_constraint :environments, "kind IN ('development', 'staging', 'production')", name: "environments_kind_check"
    add_check_constraint :environments, "production = (kind = 'production')", name: "environments_production_matches_kind"

    create_table :feature_flags do |t|
      t.references :project, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :owner, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :key, null: false, limit: 64
      t.string :name, null: false, limit: 120
      t.text :description, null: false, default: ""
      t.string :value_type, null: false
      t.string :lifecycle, null: false, default: "active"
      t.string :tags, array: true, null: false, default: []
      t.datetime :archived_at
      t.timestamps
    end
    add_index :feature_flags, %i[project_id key], unique: true
    add_index :feature_flags, %i[id project_id], unique: true
    add_index :feature_flags, :tags, using: :gin
    add_check_constraint :feature_flags, "key #{KEY_FORMAT}", name: "feature_flags_key_format"
    add_check_constraint :feature_flags, "value_type IN ('boolean', 'string', 'number', 'json')", name: "feature_flags_value_type_check"
    add_check_constraint :feature_flags, "lifecycle IN ('active', 'permanent', 'deprecated', 'archived')", name: "feature_flags_lifecycle_check"
    add_check_constraint :feature_flags, "(lifecycle = 'archived') = (archived_at IS NOT NULL)", name: "feature_flags_archived_at_matches_lifecycle"

    create_table :flag_variations do |t|
      t.references :feature_flag, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.string :key, null: false, limit: 64
      t.string :name, null: false, default: "", limit: 120
      t.jsonb :value, null: false
      t.integer :position, null: false, default: 0
      t.datetime :archived_at
      t.timestamps
    end
    add_index :flag_variations, %i[feature_flag_id key], unique: true
    add_check_constraint :flag_variations, "key #{KEY_FORMAT}", name: "flag_variations_key_format"

    # project_id is carried on the config so that one pair of composite foreign
    # keys guarantees the flag and the environment belong to the same project.
    create_table :flag_configs do |t|
      t.bigint :project_id, null: false
      t.bigint :feature_flag_id, null: false
      t.bigint :environment_id, null: false
      t.boolean :enabled, null: false, default: false
      t.bigint :current_version_id
      t.integer :lock_version, null: false, default: 0
      t.timestamps
    end
    add_index :flag_configs, %i[feature_flag_id environment_id], unique: true
    add_index :flag_configs, %i[feature_flag_id project_id]
    add_index :flag_configs, %i[environment_id project_id]
    add_foreign_key :flag_configs, :feature_flags, column: %i[feature_flag_id project_id],
      primary_key: %i[id project_id], on_delete: :restrict, name: "fk_flag_configs_flag_same_project"
    add_foreign_key :flag_configs, :environments, column: %i[environment_id project_id],
      primary_key: %i[id project_id], on_delete: :restrict, name: "fk_flag_configs_environment_same_project"

    create_table :flag_versions do |t|
      t.references :flag_config, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :restrict }
      t.integer :version_number, null: false
      t.jsonb :snapshot, null: false
      t.string :change_kind, null: false
      t.text :reason, null: false, default: ""
      t.string :checksum, null: false, limit: 64
      t.datetime :created_at, null: false
    end
    add_index :flag_versions, %i[flag_config_id version_number], unique: true
    add_index :flag_versions, %i[id flag_config_id], unique: true
    add_check_constraint :flag_versions, "version_number > 0", name: "flag_versions_number_positive"
    add_check_constraint :flag_versions, "jsonb_typeof(snapshot) = 'object'", name: "flag_versions_snapshot_object"

    add_index :flag_configs, %i[current_version_id id]
    add_foreign_key :flag_configs, :flag_versions, column: %i[current_version_id id],
      primary_key: %i[id flag_config_id], on_delete: :restrict, name: "fk_flag_configs_current_version_is_own"

    create_table :segments do |t|
      t.references :project, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.string :key, null: false, limit: 64
      t.string :name, null: false, limit: 120
      t.text :description, null: false, default: ""
      t.datetime :archived_at
      t.timestamps
    end
    add_index :segments, %i[project_id key], unique: true
    add_check_constraint :segments, "key #{KEY_FORMAT}", name: "segments_key_format"

    create_table :segment_versions do |t|
      t.references :segment, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :restrict }
      t.integer :version_number, null: false
      t.jsonb :conditions, null: false
      t.datetime :created_at, null: false
    end
    add_index :segment_versions, %i[segment_id version_number], unique: true
    add_check_constraint :segment_versions, "version_number > 0", name: "segment_versions_number_positive"
    add_check_constraint :segment_versions, "jsonb_typeof(conditions) = 'array'", name: "segment_versions_conditions_array"
  end
end
