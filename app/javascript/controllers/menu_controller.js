import { Controller } from "@hotwired/stimulus"

// Closes a <details> menu on Escape, on an outside click and when focus leaves.
export default class extends Controller {
  connect() {
    this.outside = (event) => { if (!this.element.contains(event.target)) this.close() }
    document.addEventListener("click", this.outside)
  }

  disconnect() {
    document.removeEventListener("click", this.outside)
  }

  escape(event) {
    if (!this.element.open) return
    event.stopPropagation()
    this.close()
    this.element.querySelector("summary").focus()
  }

  leave(event) {
    if (event.relatedTarget && !this.element.contains(event.relatedTarget)) this.close()
  }

  close() {
    this.element.open = false
  }
}
