import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "source", "label" ]

  async copy() {
    const text = this.sourceTarget.value ?? this.sourceTarget.textContent
    try {
      await navigator.clipboard.writeText(text.trim())
      this.say("Copied")
    } catch {
      this.select()
      this.say("Press Ctrl+C")
    }
  }

  select() {
    if (this.sourceTarget.select) return this.sourceTarget.select()
    const range = document.createRange()
    range.selectNodeContents(this.sourceTarget)
    getSelection().removeAllRanges()
    getSelection().addRange(range)
  }

  say(text) {
    this.original ??= this.labelTarget.textContent
    this.labelTarget.textContent = text
    clearTimeout(this.timer)
    this.timer = setTimeout(() => { this.labelTarget.textContent = this.original }, 2000)
  }
}
