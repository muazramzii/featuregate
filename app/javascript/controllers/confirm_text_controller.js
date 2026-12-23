import { Controller } from "@hotwired/stimulus"

// Enables the button once the exact phrase is typed. The server checks again.
export default class extends Controller {
  static targets = [ "input", "button" ]
  static values = { phrase: String }

  connect() {
    this.check()
  }

  check() {
    this.buttonTarget.disabled = this.inputTarget.value !== this.phraseValue
  }
}
