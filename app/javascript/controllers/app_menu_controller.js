import { Controller } from "@hotwired/stimulus"

// Mobile menu of the SideCare shell (AppShell in SideCare Analytics): a modal <dialog> holding a copy of the sidebar's
// navigation, with the focus kept inside, closed by Escape, a click outside it, a followed link or the window
// growing to the desktop width (where the sidebar shows the navigation itself).
export default class extends Controller {
  static targets = ["button", "dialog", "nav", "slot"]

  connect() {
    // The navigation is written once in the page; the dialog gets a copy, without the duplicate ids.
    if (!this.slotTarget.firstElementChild) {
      const copy = this.navTarget.cloneNode(true)
      copy.removeAttribute("data-app-menu-target")
      copy.setAttribute("aria-label", "Navigation principale (menu)")
      this.slotTarget.appendChild(copy)
    }
    this.desktop = window.matchMedia("(min-width: 64rem)")
    this.onDesktop = () => { if (this.desktop.matches) this.close() }
    this.desktop.addEventListener("change", this.onDesktop)
  }

  disconnect() {
    this.desktop?.removeEventListener("change", this.onDesktop)
    this.close()
  }

  toggle() {
    this.dialogTarget.open ? this.close() : this.open()
  }

  open() {
    if (typeof this.dialogTarget.showModal !== "function") return
    this.overflow = document.body.style.overflow
    document.body.style.overflow = "hidden"
    this.dialogTarget.showModal()
    this.buttonTarget.setAttribute("aria-expanded", "true")
  }

  close() {
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  closed() {
    document.body.style.overflow = this.overflow || ""
    this.buttonTarget.setAttribute("aria-expanded", "false")
    this.buttonTarget.focus()
  }

  backdrop(event) {
    if (event.target === this.dialogTarget || event.target.closest("a[href]")) this.close()
  }

  trap(event) {
    if (event.key !== "Tab") return
    const controls = Array.from(this.dialogTarget.querySelectorAll("button, a[href]")).filter((el) => !el.disabled)
    const first = controls[0]
    const last = controls[controls.length - 1]
    if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last.focus() }
    else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus() }
  }
}
