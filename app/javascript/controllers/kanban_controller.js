import { Controller } from "@hotwired/stimulus"
import { csrfFetch } from "lib/csrf_fetch"

// "Démarches de renouvellement": a company's new-contracts card dropped on another column moves to that step. The card moves at
// once and the step is saved in JSON (the page keeps its place); if the server refuses, it goes back where it was.
export default class extends Controller {
  static targets = ["column"]

  connect() {
    this.element.addEventListener("pointerdown", this.holdStill, true)
    this.element.addEventListener("dragstart", this.dragStart)
    this.element.addEventListener("dragend", this.dragEnd)
    this.columnTargets.forEach((column) => {
      column.addEventListener("dragover", this.dragOver)
      column.addEventListener("dragleave", this.dragLeave)
      column.addEventListener("drop", this.drop)
    })
  }

  disconnect() {
    this.element.removeEventListener("pointerdown", this.holdStill, true)
    this.element.removeEventListener("dragstart", this.dragStart)
    this.element.removeEventListener("dragend", this.dragEnd)
    this.columnTargets.forEach((column) => {
      column.removeEventListener("dragover", this.dragOver)
      column.removeEventListener("dragleave", this.dragLeave)
      column.removeEventListener("drop", this.drop)
    })
  }

  // A draggable card swallows clicks that move by a pixel (they start a drag) and won't let a date field be typed in:
  // pressed on a control - a check's label, a date, a select, a note -, the card stops being draggable until released.
  holdStill = (event) => {
    if (!event.target.closest("input, select, textarea, button, label, summary, a, [contenteditable]")) return
    const card = event.target.closest(".kanban-card[draggable='true']")
    if (!card) return
    card.draggable = false
    const release = () => {
      card.draggable = true
      document.removeEventListener("pointerup", release, true)
      document.removeEventListener("pointercancel", release, true)
    }
    document.addEventListener("pointerup", release, true)
    document.addEventListener("pointercancel", release, true)
  }

  dragStart = (event) => {
    const card = event.target.closest?.(".kanban-card[draggable='true']")
    if (!card) return
    this.dragged = card
    card.classList.add("is-dragging")
    event.dataTransfer.effectAllowed = "move"
    event.dataTransfer.setData("text/plain", card.dataset.companyId)
  }

  dragEnd = () => {
    this.dragged?.classList.remove("is-dragging")
    this.dragged = null
    this.columnTargets.forEach((column) => column.classList.remove("is-drop-target"))
  }

  dragOver = (event) => {
    if (!this.dragged) return
    event.preventDefault()
    event.dataTransfer.dropEffect = "move"
    event.currentTarget.classList.add("is-drop-target")
  }

  dragLeave = (event) => {
    if (!event.currentTarget.contains(event.relatedTarget)) event.currentTarget.classList.remove("is-drop-target")
  }

  drop = async (event) => {
    event.preventDefault()
    const card = this.dragged
    const column = event.currentTarget
    column.classList.remove("is-drop-target")
    if (!card) return
    const from = card.closest(".kanban-column")
    if (from === column) return

    this.place(card, column)
    // A card just moved is no longer late at its step ("Onboarding en cours").
    const stalled = card.classList.contains("is-stalled")
    card.classList.remove("is-stalled")
    const error = await this.save(card, column.dataset.step)
    if (error !== null) {
      this.place(card, from)
      card.classList.toggle("is-stalled", stalled)
      window.alert(error || "L'étape n'a pas pu être enregistrée.")
    }
  }

  // Puts the card in the column in its alphabetical place, its select on the column's step, and recounts.
  place(card, column) {
    const list = column.querySelector(".kanban-cards")
    const name = card.querySelector("strong").textContent.trim()
    const next = [...list.querySelectorAll(".kanban-card")].find((other) =>
      other !== card && other.querySelector("strong").textContent.trim().localeCompare(name, "fr", { sensitivity: "base" }) > 0)
    list.insertBefore(card, next || null)
    const select = card.querySelector("select[name='step']")
    if (select) select.value = column.dataset.step
    this.columnTargets.forEach((c) => {
      const count = c.querySelectorAll(".kanban-card").length
      c.querySelector("[data-kanban-count]").textContent = count
      c.querySelector(".kanban-empty").hidden = count > 0
    })
  }

  // null once saved; otherwise the server's reason, or "" without one. A card with several forms marks its step's one.
  async save(card, step) {
    const form = card.querySelector("form[data-kanban-step-form]") || card.querySelector("form")
    const body = new FormData(form)
    body.set("step", step)
    try {
      const response = await csrfFetch(form.action, {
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
