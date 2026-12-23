import { Controller } from "@hotwired/stimulus"

// Hover and arrow-key readout for a column chart. The same numbers are in the
// table under the chart.
export default class extends Controller {
  static targets = [ "bar", "tooltip" ]
  static values = { points: Array }

  move(event) {
    const box = this.element.getBoundingClientRect()
    const position = (event.clientX - box.left) / box.width
    this.show(Math.min(this.pointsValue.length - 1, Math.max(0, Math.floor(position * this.pointsValue.length))))
  }

  key(event) {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key]
    if (!step) return
    event.preventDefault()
    const last = this.pointsValue.length - 1
    this.show(Math.min(last, Math.max(0, (this.index ?? (step > 0 ? -1 : last + 1)) + step)))
  }

  show(index) {
    this.index = index
    this.element.dataset.active = ""
    this.barTargets.forEach((bar) => bar.toggleAttribute("data-on", Number(bar.dataset.index) === index))
    const [ label, value, changes ] = this.pointsValue[index]
    this.tooltipTarget.replaceChildren(...[ `${label}: ${value}`, ...changes ].map((text) => {
      const line = document.createElement("p")
      line.textContent = text
      return line
    }))
    this.tooltipTarget.hidden = false
    const width = this.element.clientWidth
    const half = this.tooltipTarget.offsetWidth / 2
    const centre = ((index + 0.5) / this.pointsValue.length) * width
    this.tooltipTarget.style.left = `${Math.min(width - half * 2, Math.max(0, centre - half))}px`
  }

  hide() {
    this.index = undefined
    delete this.element.dataset.active
    this.barTargets.forEach((bar) => bar.removeAttribute("data-on"))
    this.tooltipTarget.hidden = true
  }
}
