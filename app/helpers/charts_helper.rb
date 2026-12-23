# Server-rendered charts. Positions are percentages and heights are pixels, so
# no inline styles are needed and the content security policy stays strict.
module ChartsHelper
  PLOT_HEIGHT = 160
  SLOTS = 6

  def compact_number(value) = number_to_human(value, units: { thousand: "k", million: "M", billion: "B" }, format: "%n%u", precision: 3)

  # The smallest 1, 2 or 5 times a power of ten that covers the data.
  def axis_top(maximum)
    return 4 if maximum <= 4

    power = 10**Math.log10(maximum).floor
    [ 1, 2, 4, 5, 10 ].map { |step| step * power }.find { |top| top >= maximum }
  end

  # versions are configuration changes to mark on the chart. nil leaves changes
  # out altogether, which is right where the numbers belong to many flags.
  def column_chart(timeline, range:, label:, versions: nil)
    changes = Array(versions).select { |version| range.position_of(version.created_at).between?(0, timeline.size) }
      .group_by { |version| range.position_of(version.created_at).floor.clamp(0, timeline.size - 1) }
    points = timeline.each_with_index.map do |(time, count), index|
      [ range.label_for(time), number_with_delimiter(count), changes.fetch(index, []).map { |version| change_text(version, range) } ]
    end
    render "shared/column_chart", timeline: timeline, points: points, top: axis_top(timeline.map(&:last).max), range: range, label: label,
      changes: (changes if versions)
  end

  def change_text(version, range)
    time = version.created_at.utc.strftime(range.unit == :hour ? "%H:%M" : "%-d %b, %H:%M")
    "#{time} #{kind_label(version.change_kind)}, version #{version.version_number}"
  end

  # Colour belongs to the variation's place on the flag, so it stays the same
  # on every page. "Off" for a boolean flag is the absence of the feature and
  # stays neutral.
  def variation_slot(flag, key)
    return key == "on" ? "slot-1" : "slot-rest" if flag.boolean?

    index = flag.flag_variations.index { |variation| variation.key == key }
    index && index < SLOTS ? "slot-#{index + 1}" : "slot-rest"
  end

  # Weights in the order of the flag's variations, whatever order they were stored in.
  def ordered_weights(flag, weights) = weights.slice(*(flag.flag_variations.map(&:key) | weights.keys))

  def describe_weights(flag, weights) = Snapshots::Describer.weights(ordered_weights(flag, weights))

  def split_bar(flag, weights, label:)
    offset = 0
    segments = ordered_weights(flag, weights).map do |key, points|
      rect = tag.rect(x: "#{offset / 100.0}%", y: 0, width: "#{points / 100.0}%", height: "100%", class: variation_slot(flag, key))
      offset += points
      rect
    end
    tag.svg(safe_join(segments), class: "split", role: "img", "aria-label": label)
  end

  def meter(share, slot: "slot-1")
    tag.svg(class: "meter", "aria-hidden": true) do
      concat tag.rect(width: "100%", height: "100%", rx: 2, class: "meter-track")
      concat tag.rect(width: "#{(share * 100).round(2)}%", height: "100%", rx: 2, class: slot) if share.positive?
    end
  end

  def share(count, total) = total.zero? ? 0.0 : count.fdiv(total)

  def share_text(count, total)
    value = share(count, total) * 100
    return "0%" if value.zero?

    value < 0.1 ? "<0.1%" : "#{number_with_precision(value, precision: 1, strip_insignificant_zeros: true)}%"
  end
end
