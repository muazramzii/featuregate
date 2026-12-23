import { Controller } from "@hotwired/stimulus"

// Shows percentage inputs only for a rollout and says how far the total is
// from 100. Adds in basis points to avoid floating point surprises.
export default class extends Controller {
  static targets = [ "mode", "panel", "input", "total" ]

  connect() {
    this.update()
  }

  update() {
    const mode = this.modeTargets.find((field) => field.type !== "radio" || field.checked)
    const rollout = mode?.value === "rollout"
    this.panelTarget.hidden = !rollout
    this.inputTargets.forEach((input) => { input.disabled = !rollout })
    if (rollout) this.showTotal()
  }

  showTotal() {
    const points = this.inputTargets.reduce((sum, input) => sum + Math.round((parseFloat(input.value) || 0) * 100), 0)
    const text = (value) => `${value / 100}%`
    const problem = points !== 10000
    this.totalTarget.textContent = problem ? `Total ${text(points)}. ${points < 10000 ? `${text(10000 - points)} left to assign` : `${text(points - 10000)} too much`}.` : "Total 100%"
    this.totalTarget.classList.toggle("text-bad", problem)
  }

  even() {
    const share = Math.floor(10000 / this.inputTargets.length)
    this.inputTargets.forEach((input, index) => {
      input.value = (index === 0 ? 10000 - share * (this.inputTargets.length - 1) : share) / 100
    })
    this.showTotal()
  }
}
