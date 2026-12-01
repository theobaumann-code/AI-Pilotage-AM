import { Controller } from "@hotwired/stimulus"

// "Pipeline Sales PRO": picking an AM on a deal's card saves it in JSON, the page staying where it is. A signed deal
// left without an AM stays highlighted; if the server refuses, the select goes back to the previous AM.
export default class extends Controller {
  connect() {
    this.element.querySelectorAll(".sales-pro-assign select").forEach((select) => { select.dataset.previous = select.value })
  }

  async save(event) {
    const form = event.currentTarget
    const select = form.querySelector("select[name='user_id']")
    const card = form.closest(".kanban-card")
    select.disabled = true
    let saved = false
    try {
      const body = new FormData(form)
      body.set("user_id", select.value)
      const response = await fetch(form.action, {
        method: "POST",
        body,
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content }
      })
      saved = response.status === 204
    } catch {
      saved = false
    }
    select.disabled = false
    if (saved) {
      select.dataset.previous = select.value
      card.querySelector(".sales-pro-assigned-by")?.remove()
      card.classList.toggle("is-to-assign", card.dataset.won === "true" && select.value === "")
      card.classList.add("is-saved")
      setTimeout(() => card.classList.remove("is-saved"), 1200)
    } else {
      select.value = select.dataset.previous || ""
      window.alert("L'attribution n'a pas pu être enregistrée.")
    }
  }
}
