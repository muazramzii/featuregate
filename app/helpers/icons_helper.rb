# Drawn for this product on a 16px grid with square ends. Icons are always
# decorative here: the text next to them carries the meaning.
module IconsHelper
  ICONS = {
    overview: "M2.5 13.5h11M4 11V8M8 11V3.5M12 11V6",
    projects: "M2.5 4.5v8h11v-6.5h-6l-1.5-1.5z",
    flags: "M4 14V2.5h8.5L10.5 6l2 3.5H4",
    segments: "M2.5 5.5h11M2.5 10.5h11M6 3v5M10.5 8v5",
    releases: "M2.5 12.5h3v-3h3v-3h3v-3h2",
    analytics: "M2.5 2.5v11h11M5 10.5l2.5-3 2 1.5 3.5-4.5",
    audit: "M4 2.5h8v11H4zM6 5.5h4M6 8h4M6 10.5h2",
    keys: "M9.5 6.5l4-4M11.5 4.5l1.5 1.5M9.8 9.2a3 3 0 1 1-3-3 3 3 0 0 1 3 3z",
    settings: "M2.5 4.5h5M10.5 4.5h3M7.5 3v3h3V3zM2.5 11.5h3M8.5 11.5h5M5.5 10v3h3v-3z",
    docs: "M8 4v9.5M8 4C6.5 3 4.5 2.75 2.5 3v9.5c2-.25 4 0 5.5 1 1.5-1 3.5-1.25 5.5-1V3C11.5 2.75 9.5 3 8 4z",
    members: "M5.5 8a2.25 2.25 0 1 0 0-4.5 2.25 2.25 0 0 0 0 4.5zM1.5 13c0-2 1.5-3 4-3s4 1 4 3M10.5 3.75a2.25 2.25 0 0 1 0 4.25M11.5 10.25c2 .25 3 1.25 3 2.75",
    search: "M7 11.5a4.5 4.5 0 1 0 0-9 4.5 4.5 0 0 0 0 9zM10.5 10.5l3.5 3.5",
    menu: "M2.5 4h11M2.5 8h11M2.5 12h11",
    close: "M3.5 3.5l9 9M12.5 3.5l-9 9",
    chevron: "M4 6l4 4 4-4",
    check: "M3 8.5l3.5 3.5L13 4.5",
    alert: "M8 2.5l6 11H2zM8 6.5v3.5M8 11.5v.75",
    stop: "M5.5 2.5h5l3 3v5l-3 3h-5l-3-3v-5zM6 6l4 4M10 6l-4 4",
    lock: "M3.5 7.5h9v6h-9zM5.5 7.5v-2a2.5 2.5 0 0 1 5 0v2",
    off: "M8 2.5v5M5 4.25a5 5 0 1 0 6 0",
    clock: "M8 13.5a5.5 5.5 0 1 0 0-11 5.5 5.5 0 0 0 0 11zM8 5v3.25l2 1.25",
    plus: "M8 3v10M3 8h10",
    up: "M4 9.5l4-4 4 4",
    down: "M4 6.5l4 4 4-4",
    copy: "M5.5 5.5h8v8h-8zM10.5 5.5v-3h-8v8h3",
    back: "M7 3.5L2.5 8 7 12.5M3 8h10.5",
    undo: "M5.5 3L2.5 6l3 3M3 6h6.5a3.5 3.5 0 0 1 0 7H6",
    dots: "M3 8h1M7.5 8h1M12 8h1"
  }.freeze

  def icon(name, size: 16, **options)
    tag.svg(tag.path(d: ICONS.fetch(name)), width: size, height: size, viewBox: "0 0 16 16", fill: "none", stroke: "currentColor",
      "stroke-width": 1.5, "stroke-linecap": "square", "stroke-linejoin": "miter", "aria-hidden": true, **options)
  end
end
