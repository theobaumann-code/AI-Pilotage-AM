import { Controller } from "@hotwired/stimulus"
import { csrfFetch } from "lib/csrf_fetch"

// "Onboarding en cours": a card's checks are saved in JSON, one by one, without reloading the page - so they can be ticked
// in a row. The "n/4" badge follows; if the server refuses a check, its box goes back as it was and says why.
export default class extends Controller {
  static targets = ["badge"]

  async toggle(event) {
    const box = event.target
    const form = box.form
    this.recount()
    const error = await this.save(form)
    if (error !== null) {
      box.checked = !box.checked
      this.recount()
      window.alert(error || "Le point de contrôle n'a pas pu être enregistré.")
    }
  }

  recount() {
    const boxes = this.element.querySelectorAll("input[type=checkbox]")
    const done = [...boxes].filter((box) => box.checked).length
    this.badgeTarget.textContent = `${done}/${boxes.length}`
    this.badgeTarget.classList.toggle("ok", done === boxes.length)
    this.badgeTarget.classList.toggle("reader", done !== boxes.length)
  }

  // null once saved; otherwise the server's reason, or "" without one.
  async save(form) {
    try {
      const response = await csrfFetch(form.action, {
        method: "POST",
        body: new FormData(form),
        headers: { Accept: "application/json" }
      })
      if (response.status === 204) return null
      const answer = await response.json().catch(() => ({}))
      return answer.error || ""
    } catch {
      return ""
    }
  }
}
