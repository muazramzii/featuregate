module ApplicationHelper
  def page_title(title)
    content_for(:title, title)
    title
  end

  def nav_link(label, path, icon_name, active:, count: nil)
    link_to path, class: "nav-link", "aria-current": ("page" if active) do
      concat icon(icon_name)
      concat label
      concat tag.span(count, class: "nav-count", "aria-label": "#{count} waiting") if count.to_i.positive?
    end
  end

  # The same page in another environment. Requests, plans and versions exist in
  # one environment only, so those pages lead to the matching list instead.
  def switch_environment_path(environment)
    return overview_path(env_key: environment.key) if current_environment.nil?

    case [ controller_name, action_name ]
    in [ "change_requests" | "rollout_plans" | "releases", _ ] then releases_path(env_key: environment.key)
    in [ "flags", "version" | "rollback" ] then history_flag_path(env_key: environment.key, key: @flag.key)
    in [ "flag_copies", _ ] then flag_copy_path(env_key: environment.key, flag_key: @flag.key)
    in [ "flags", "update_targeting" ] then targeting_flag_path(env_key: environment.key, key: @flag.key)
    in [ "api_keys", _ ] then api_keys_path(env_key: environment.key)
    in [ "flags" | "segments" => name, "create" ] then url_for(controller: name, action: "new", env_key: environment.key)
    in [ _, _ ] if request.get? || request.head? then url_for(request.query_parameters.except(:page).merge(request.path_parameters, env_key: environment.key, only_path: true))
    else overview_path(env_key: environment.key)
    end
  end

  def time_ago(time)
    return "never" if time.nil?

    words = time.future? ? "in #{distance_of_time_in_words_to_now(time)}" : "#{time_ago_in_words(time)} ago"
    tag.time(words, datetime: time.utc.iso8601, title: exact_time(time))
  end

  def exact_time(time) = time.utc.strftime("%-d %b %Y, %H:%M UTC")

  def time_tag_utc(time) = tag.time(exact_time(time), datetime: time.utc.iso8601)

  STATE_BADGES = {
    "draft" => [ "Draft", nil, :audit ], "pending" => [ "Needs review", "warn", :clock ], "approved" => [ "Approved", "accent", :check ],
    "applied" => [ "Applied", "good", :check ], "rejected" => [ "Rejected", "bad", :close ], "cancelled" => [ "Cancelled", nil, :close ],
    "stale" => [ "Out of date", nil, :clock ], "pending_approval" => [ "Needs review", "warn", :clock ], "active" => [ "Running", "accent", :releases ],
    "paused" => [ "Stopped by brake", "bad", :stop ], "reverted" => [ "Put back by brake", "bad", :undo ],
    "completed" => [ "Completed", "good", :check ], "revoked" => [ "Revoked", "bad", :close ], "expired" => [ "Expired", nil, :clock ]
  }.freeze

  def state_badge(state, label: nil)
    text, tone, icon_name = STATE_BADGES.fetch(state.to_s)
    badge(label || text, tone: tone, icon_name: icon_name)
  end

  def badge(text, tone: nil, icon_name: nil)
    tag.span(class: [ "badge", ("badge-#{tone}" if tone) ]) do
      concat icon(icon_name, size: 12) if icon_name
      concat text
    end
  end

  def on_off(enabled) = enabled ? badge("On", tone: "good", icon_name: :check) : badge("Off", icon_name: :off)

  def environment_badge(environment)
    environment.production? ? badge(environment.name, tone: "prod", icon_name: :lock) : badge(environment.name)
  end

  def json_text(value) = value.is_a?(String) ? value : JSON.generate(value)

  def problem_list(problems, title: "This was not saved")
    return if problems.blank?

    tag.div(class: "notice notice-bad", role: "alert") do
      concat icon(:alert)
      concat(tag.div do
        concat tag.p(title, class: "font-semibold")
        concat(problems.one? ? tag.p(problems.first) : tag.ul(safe_join(problems.map { |problem| tag.li(problem) }), class: "list-disc pl-4"))
      end)
    end
  end

  def field_error(record, attribute)
    messages = record.errors[attribute]
    tag.p(messages.to_sentence.upcase_first, class: "mt-1 text-bad", id: "#{attribute}_error") if messages.any?
  end

  def member_options = current_organization.users.order(:name).map { |user| [ user.name, user.id ] }
end
