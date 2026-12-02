import { Controller } from "@hotwired/stimulus"

// "TAKT par étape": a day-by-day kanban opens scrolled to today's column, the days before it to its left.
export default class extends Controller {
  static targets = ["today"]

  connect() {
    if (!this.hasTodayTarget) return
    this.element.scrollLeft = Math.max(0, this.todayTarget.offsetLeft - this.element.offsetLeft - this.element.clientWidth / 3)
  }
}
