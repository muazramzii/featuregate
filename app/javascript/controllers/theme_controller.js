import { Controller } from "@hotwired/stimulus"

// Applies the chosen theme. "system" follows the operating system while the
// page is open. The server stores the choice for signed-in people.
export default class extends Controller {
  static targets = [ "choice" ]
  static values = { choice: String, url: String }

  connect() {
    this.media = window.matchMedia("(prefers-color-scheme: dark)")
    this.follow = () => this.apply()
    this.media.addEventListener("change", this.follow)
    this.apply()
  }

  disconnect() {
    this.media.removeEventListener("change", this.follow)
  }

  choose({ params }) {
    this.choiceValue = params.choice
    this.apply()
    fetch(this.urlValue, {
      method: "PATCH",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content },
      body: JSON.stringify({ theme: params.choice })
    })
  }

  apply() {
    const dark = this.choiceValue === "dark" || (this.choiceValue === "system" && this.media.matches)
    document.documentElement.dataset.theme = dark ? "dark" : "light"
    this.choiceTargets.forEach((button) => {
      button.setAttribute("aria-pressed", button.dataset.themeChoiceParam === this.choiceValue)
    })
  }
}
