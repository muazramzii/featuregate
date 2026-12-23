import { Controller } from "@hotwired/stimulus"

// Shows the panels whose data-when lists the selected value.
export default class extends Controller {
  static targets = [ "source", "panel" ]

  connect() {
    this.update()
  }

  update() {
    const value = this.sourceTarget.value
    this.panelTargets.forEach((panel) => {
      const shown = panel.dataset.when.split(" ").includes(value)
      panel.hidden = !shown
      panel.querySelectorAll("input, select, textarea").forEach((input) => { input.disabled = !shown })
    })
  }
}
