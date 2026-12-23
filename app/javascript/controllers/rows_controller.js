import { Controller } from "@hotwired/stimulus"

// A list of form rows built from a <template>. NEW_ROW in the template becomes
// a unique id, and the order on the page is the order that is submitted.
// Lists can be nested: each controller only handles its own rows.
export default class extends Controller {
  static targets = [ "list", "template", "add", "empty", "status" ]
  static values = { max: { type: Number, default: 20 }, min: { type: Number, default: 0 }, placeholder: { type: String, default: "NEW_ROW" } }

  connect() {
    this.refresh()
  }

  add() {
    if (this.rows.length >= this.maxValue) return
    const id = `n${Date.now().toString(36)}${Math.floor(Math.random() * 1e6).toString(36)}`
    this.listTarget.insertAdjacentHTML("beforeend", this.templateTarget.innerHTML.replaceAll(this.placeholderValue, id))
    this.refresh()
    this.changed()
    this.rows.at(-1).querySelector("input:not([type=hidden]), select, textarea")?.focus()
  }

  remove(event) {
    const row = this.rowFor(event)
    const next = row.nextElementSibling ?? row.previousElementSibling
    row.remove()
    this.refresh()
    this.changed()
    this.announce("Removed")
    ;(next?.querySelector("input:not([type=hidden]), select, button") ?? (this.hasAddTarget && this.addTarget))?.focus()
  }

  up(event) {
    const row = this.rowFor(event)
    if (row.previousElementSibling) this.move(event, () => row.previousElementSibling.before(row))
  }

  down(event) {
    const row = this.rowFor(event)
    if (row.nextElementSibling) this.move(event, () => row.nextElementSibling.after(row))
  }

  move(event, action) {
    const button = event.currentTarget
    action()
    this.refresh()
    this.changed()
    button.focus()
    this.announce(`Moved to position ${this.rows.indexOf(this.rowFor({ currentTarget: button })) + 1} of ${this.rows.length}`)
  }

  refresh() {
    const rows = this.rows
    rows.forEach((row, index) => {
      const number = row.querySelector("[data-row-number]")
      if (number) number.textContent = index + 1
      this.own(row, "[data-row-up]").forEach((button) => { button.disabled = index === 0 })
      this.own(row, "[data-row-down]").forEach((button) => { button.disabled = index === rows.length - 1 })
      this.own(row, "[data-row-remove]").forEach((button) => { button.disabled = rows.length <= this.minValue })
    })
    if (this.hasEmptyTarget) this.emptyTarget.hidden = rows.length > 0
    if (this.hasAddTarget) this.addTarget.disabled = rows.length >= this.maxValue
  }

  // Tells the surrounding form that something changed without an input event.
  changed() {
    this.element.dispatchEvent(new Event("change", { bubbles: true }))
  }

  // Leaves out buttons that belong to a list nested inside this one.
  own(row, selector) {
    return Array.from(row.querySelectorAll(selector)).filter((button) => button.closest("[data-controller~=rows]") === this.element)
  }

  announce(message) {
    if (this.hasStatusTarget) this.statusTarget.textContent = message
  }

  rowFor(event) {
    let node = event.currentTarget
    while (node && node.parentElement !== this.listTarget) node = node.parentElement
    return node
  }

  get rows() {
    return Array.from(this.listTarget.children)
  }
}
