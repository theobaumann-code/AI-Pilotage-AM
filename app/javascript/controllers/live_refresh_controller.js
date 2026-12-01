import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

export default class extends Controller {
  connect() {
    this.timer = window.setInterval(() => {
      if (document.visibilityState === "visible" && !document.activeElement?.closest("form")) {
        Turbo.visit(window.location.href, { action: "replace" })
      }
    }, 60000)
  }

  disconnect() {
    window.clearInterval(this.timer)
  }
}
