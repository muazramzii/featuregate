import { Controller } from "@hotwired/stimulus"

// Warns before leaving a form with edits that have not been saved.
export default class extends Controller {
  static values = { dirty: Boolean }

  connect() {
    this.unload = (event) => { if (this.dirtyValue) event.preventDefault() }
    this.visit = (event) => {
      if (this.dirtyValue && !window.confirm("Leave without saving your changes?")) event.preventDefault()
    }
    window.addEventListener("beforeunload", this.unload)
    document.addEventListener("turbo:before-visit", this.visit)
  }

  disconnect() {
    window.removeEventListener("beforeunload", this.unload)
    document.removeEventListener("turbo:before-visit", this.visit)
  }

  mark() {
    this.dirtyValue = true
  }

  // A preview submits the same form without saving it.
  submitted(event) {
    if (!event.detail?.formSubmission?.submitter?.hasAttribute("data-preview")) this.dirtyValue = false
  }
}
