# A change request can copy what the flag serves in another environment. It keeps
# the exact version the copy was taken from, so that a reviewer can open it.
class AddCopySourceToChangeRequests < ActiveRecord::Migration[8.1]
  KINDS = %w[change rollback].freeze
  FROZEN = %w[proposed_snapshot proposed_checksum base_version_id flag_config_id requester_id].freeze

  def up
    add_reference :change_requests, :source_version, foreign_key: { to_table: :flag_versions, on_delete: :restrict }
    replace_kinds(KINDS + %w[copy])
    add_check_constraint :change_requests, "(kind = 'copy') = (source_version_id IS NOT NULL)", name: "change_requests_copy_has_source"
    replace_freeze_function(FROZEN + %w[kind source_version_id])
  end

  def down
    replace_freeze_function(FROZEN)
    remove_check_constraint :change_requests, name: "change_requests_copy_has_source"
    execute "UPDATE change_requests SET kind = 'change' WHERE kind = 'copy'"
    replace_kinds(KINDS)
    remove_reference :change_requests, :source_version
  end

  private

  def replace_kinds(kinds)
    remove_check_constraint :change_requests, name: "change_requests_kind_check"
    add_check_constraint :change_requests, "kind IN (#{kinds.map { |kind| connection.quote(kind) }.join(', ')})", name: "change_requests_kind_check"
  end

  def replace_freeze_function(columns)
    changed = columns.map { |column| "NEW.#{column} IS DISTINCT FROM OLD.#{column}" }.join("\n    OR ")
    execute <<~SQL
      CREATE OR REPLACE FUNCTION featuregate_freeze_submitted_change() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF OLD.state <> 'draft' AND (
             #{changed}) THEN
          RAISE EXCEPTION 'a submitted change request cannot be edited' USING ERRCODE = 'integrity_constraint_violation';
        END IF;
        RETURN NEW;
      END;
      $$;
    SQL
  end
end
