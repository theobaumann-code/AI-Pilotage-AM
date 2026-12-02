import { Controller } from "@hotwired/stimulus"
import { csrfFetch } from "lib/csrf_fetch"

// "Onboarding en cours": picking a card's CSM saves it in JSON, the page staying where it is - so CSMs can be named on
// several cards in a row. The pill turns blue once named; if the server refuses, the select goes back to the previous CSM.
export default class extends Controller {
  static targets = ["select"]

  connect() {
    this.previous = this.selectTarget.value
  }

  async save() {
    const select = this.selectTarget
    select.disabled = true
    const body = new FormData(this.element)
    body.set("csm_id", select.value)
    const error = await this.post(body)
    select.disabled = false
    if (error === null) {
      this.previous = select.value
      this.element.classList.toggle("is-empty", select.value === "")
    } else {
      select.value = this.previous
      window.alert(error || "Le CSM n'a pas pu être enregistré.")
    }
  }

  // null once saved; otherwise the server's reason, or "" without one.
  async post(body) {
    try {
      const response = await csrfFetch(this.element.action, {
        method: "POST",
        body,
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
