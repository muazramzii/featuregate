# Append-only history is enforced in PostgreSQL as well as in the models, so a
# stray update_all or console session cannot rewrite it. A database superuser
# can still disable triggers: this is a guard rail, not tamper-proof storage.
class AddImmutabilityTriggers < ActiveRecord::Migration[8.1]
  APPEND_ONLY = %w[flag_versions segment_versions audit_events].freeze

  def up
    execute <<~SQL
      CREATE FUNCTION featuregate_reject_history_change() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'DELETE' AND TG_TABLE_NAME = 'audit_events'
           AND current_setting('featuregate.allow_audit_purge', true) = 'on' THEN
          RETURN OLD;
        END IF;
        RAISE EXCEPTION '% is append-only', TG_TABLE_NAME USING ERRCODE = 'integrity_constraint_violation';
      END;
      $$;
    SQL

    APPEND_ONLY.each do |table|
      execute <<~SQL
        CREATE TRIGGER #{table}_append_only BEFORE UPDATE OR DELETE ON #{table}
        FOR EACH ROW EXECUTE FUNCTION featuregate_reject_history_change();
      SQL
    end

    execute <<~SQL
      CREATE FUNCTION featuregate_freeze_variation() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF NEW.key IS DISTINCT FROM OLD.key OR NEW.value IS DISTINCT FROM OLD.value
           OR NEW.feature_flag_id IS DISTINCT FROM OLD.feature_flag_id THEN
          RAISE EXCEPTION 'variation keys and values are immutable' USING ERRCODE = 'integrity_constraint_violation';
        END IF;
        RETURN NEW;
      END;
      $$;
      CREATE TRIGGER flag_variations_immutable BEFORE UPDATE ON flag_variations
      FOR EACH ROW EXECUTE FUNCTION featuregate_freeze_variation();

      CREATE FUNCTION featuregate_freeze_submitted_change() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF OLD.state <> 'draft' AND (
             NEW.proposed_snapshot IS DISTINCT FROM OLD.proposed_snapshot
          OR NEW.proposed_checksum IS DISTINCT FROM OLD.proposed_checksum
          OR NEW.base_version_id IS DISTINCT FROM OLD.base_version_id
          OR NEW.flag_config_id IS DISTINCT FROM OLD.flag_config_id
          OR NEW.requester_id IS DISTINCT FROM OLD.requester_id) THEN
          RAISE EXCEPTION 'a submitted change request cannot be edited' USING ERRCODE = 'integrity_constraint_violation';
        END IF;
        RETURN NEW;
      END;
      $$;
      CREATE TRIGGER change_requests_freeze_submitted BEFORE UPDATE ON change_requests
      FOR EACH ROW EXECUTE FUNCTION featuregate_freeze_submitted_change();
    SQL
  end

  def down
    execute <<~SQL
      DROP TRIGGER change_requests_freeze_submitted ON change_requests;
      DROP TRIGGER flag_variations_immutable ON flag_variations;
      DROP FUNCTION featuregate_freeze_submitted_change();
      DROP FUNCTION featuregate_freeze_variation();
    SQL
    APPEND_ONLY.each { |table| execute "DROP TRIGGER #{table}_append_only ON #{table};" }
    execute "DROP FUNCTION featuregate_reject_history_change();"
  end
end
