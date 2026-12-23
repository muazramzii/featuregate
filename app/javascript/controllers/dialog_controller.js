import { Controller } from "@hotwired/stimulus"

// Opens a native <dialog>, which traps focus and returns it on close.
export default class extends Controller {
  static targets = [ "dialog" ]

  connect() {
    this.beforeCache = () => this.close()
    document.addEventListener("turbo:before-cache", this.beforeCache)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
  }

  open() {
    this.dialogTarget.showModal()
  }

  close() {
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  backdrop(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  // A live update must not touch a dialog somebody is typing in. Losing the open
  // attribute without a close() would also leave the whole page inert.
  keep(event) {
    if (event.target === this.dialogTarget && this.dialogTarget.open) event.preventDefault()
  }
}
