import { Controller } from "@hotwired/stimulus"
import { csrfFetch } from "lib/csrf_fetch"

// "Onboarding en cours": a card's dates (Date rdv, Envoi des mails) are saved in JSON, the page staying where it is - so
// they can be filled on several cards in a row. A date field fires "change" as soon as each part of the date is valid
// (typing the year's first digit already makes "0002"), so nothing is sent while it is typed: the date is saved when the
// field is left or Enter is pressed, or after a pause once it reads a full date. If the server refuses, the field goes
// back to the last saved date and says why.
const PAUSE = 1500

export default class extends Controller {
  static targets = ["input"]

  connect() {
    this.saved = this.inputTarget.value
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  // Each keystroke or change: wait for a pause, and only for a full date (or a cleared field).
  queue() {
    clearTimeout(this.timer)
    if (this.complete()) this.timer = setTimeout(() => this.commit(), PAUSE)
  }

  // Leaving the field, or Enter (the form's own submit).
  commit(event) {
    event?.preventDefault?.()
    clearTimeout(this.timer)
    const input = this.inputTarget
    if (input.value === this.saved) return
    if (!this.complete()) {
      if (event?.type === "blur" || event?.type === "focusout") input.value = this.saved
      return
    }
    this.save(input.value)
  }

  complete() {
    const value = this.inputTarget.value
    if (value === "") return this.inputTarget.validity.valid
    const year = Number(value.slice(0, 4))
    return year >= 2000 && year <= 2100
  }

  async save(value) {
    const input = this.inputTarget
    this.element.classList.add("is-saving")
    const error = await this.post(new FormData(this.element))
    this.element.classList.remove("is-saving")
    if (error === null) {
      this.saved = value
      this.element.classList.toggle("is-empty", value === "")
      // The mails' date takes "Mail en attente"'s highlight off the card, or puts it back.
      if (input.name === "mail_sent_on") this.element.closest(".kanban-card")?.toggleAttribute("data-mail-missing", value === "")
      // A typed date is no longer the one read in Google Agenda; "À compléter" and the crossed-out calendar follow.
      this.element.querySelectorAll(".onboarding-card-rdv-source").forEach((el) => el.remove())
      this.element.querySelectorAll("[data-date-save-when-empty]").forEach((el) => { el.hidden = value !== "" })
      this.element.querySelectorAll("i.fa-calendar, i.fa-calendar-xmark").forEach((icon) => {
        icon.classList.toggle("fa-calendar", value !== "")
        icon.classList.toggle("fa-calendar-xmark", value === "")
      })
      this.flash()
    } else {
      input.value = this.saved
      window.alert(error || "La date n'a pas pu être enregistrée.")
    }
  }

  flash() {
    this.element.classList.remove("is-saved")
    void this.element.offsetWidth
    this.element.classList.add("is-saved")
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
