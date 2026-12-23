import { Controller } from "@hotwired/stimulus"

// Shows the inputs that make sense for the chosen operator and disables the
// others so that they are not submitted.
export default class extends Controller {
  static targets = [ "operator", "part" ]

  connect() {
    this.update()
  }

  update() {
    const kind = this.operatorTarget.selectedOptions[0]?.dataset.kind ?? "scalar"
    this.partTargets.forEach((part) => {
      const shown = part.dataset.kinds.split(" ").includes(kind)
      part.hidden = !shown
      part.querySelectorAll("input, select, textarea").forEach((input) => { input.disabled = !shown })
    })
  }
}
