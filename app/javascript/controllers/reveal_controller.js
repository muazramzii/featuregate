import { Controller } from "@hotwired/stimulus"

// Shows the panels whose data-when lists the selected value, or "true" for a
// checkbox that is ticked.
export default class extends Controller {
  static targets = [ "source", "panel" ]

  connect() {
    this.update()
  }

  update() {
    const { type, checked, value: selected } = this.sourceTarget
    const value = type === "checkbox" ? String(checked) : selected
    this.panelTargets.forEach((panel) => {
      const shown = panel.dataset.when.split(" ").includes(value)
      panel.hidden = !shown
      panel.querySelectorAll("input, select, textarea").forEach((input) => { input.disabled = !shown })
    })
  }
}
