// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// Opens one of a page's shared "reassign the AM" panels (see shared/_reassign_am_panel.html.erb),
// retargeting its form to the clicked row's deal before showing it — same one-panel-per-table trick as
// the AM credentials panel, kept outside .table-scroll so it isn't clipped by that container's overflow.
window.openReassignPanel = function (panelId, formId, nameSpanId, url, label) {
  const form = document.getElementById(formId);
  form.action = url;
  document.getElementById(nameSpanId).textContent = label;
  const panel = document.getElementById(panelId);
  panel.style.display = "block";
  panel.scrollIntoView({ block: "center", behavior: "smooth" });
};

// Inline edits (each cell's own little PATCH form, answered by turbo_streams that morph its row and the summary
// cards) must leave the page where it was. Some browsers jump back to the top when the focused control - the
// "A résilier" checkbox, say - is swapped out during the morph, so the scroll position taken when the edit is
// sent is put back once each stream has rendered. GET forms (filters, search, paging) are real visits and keep
// Turbo's own scrolling.
let inlineEditScroll = null;
document.addEventListener("turbo:submit-start", (event) => {
  const method = (event.detail.formSubmission.method || "get").toString().toLowerCase();
  inlineEditScroll = method === "get" ? null : { x: window.scrollX, y: window.scrollY };
});
document.addEventListener("turbo:load", () => { inlineEditScroll = null; });
document.addEventListener("turbo:before-stream-render", (event) => {
  const saved = inlineEditScroll;
  if (!saved) return;
  const render = event.detail.render;
  event.detail.render = async (streamElement) => {
    await render(streamElement);
    // "instant", and unconditionally: a smooth scroll to the top may have started without having moved yet, and
    // only an instant scroll cancels it.
    window.scrollTo({ left: saved.x, top: saved.y, behavior: "instant" });
  };
});

// Every other reload of the page you're on - a filter, a search, a sort, a page change, or an edit answered by a
// redirect back to this page - keeps it where it was too, on every rubric, not only the ones that opted into
// keep_scroll_on_table_reloads: Turbo would otherwise send an ordinary ("advance") visit back to the top. Only a
// visit to the same path counts, and never one started from the header or the sidebar menu (clicking the current
// rubric there starts it over), nor back/forward, which Turbo already scrolls itself.
let samePageScroll = null;
let navigationClick = false;
document.addEventListener("turbo:click", (event) => {
  navigationClick = !!event.target.closest(".sc-sidebar, .sc-header, header, #sc-mobile-navigation");
});
document.addEventListener("turbo:visit", (event) => {
  const fromNav = navigationClick;
  navigationClick = false;
  const url = new URL(event.detail.url, window.location.href);
  samePageScroll = !fromNav && event.detail.action !== "restore" && url.pathname === window.location.pathname
    ? { x: window.scrollX, y: window.scrollY } : null;
});
document.addEventListener("turbo:load", () => {
  const saved = samePageScroll;
  samePageScroll = null;
  // Always scroll, even when the position still looks right: Turbo's own scroll to the top is a smooth animation
  // (the page's scroll-behavior) that hasn't moved yet at this point - an instant scroll is what cancels it.
  if (saved) window.scrollTo({ left: saved.x, top: saved.y, behavior: "instant" });
});

// A live search (see live_search_field) re-renders its table, or the whole page, while the user is still typing:
// the input they're in is replaced and the next letters would go nowhere. The new input takes over the focus, the
// caret and anything typed since the search was sent - which it then searches for in turn.
let liveSearch = null;
const rememberLiveSearch = () => {
  const input = document.activeElement;
  liveSearch = input?.matches(".table-search") ? { name: input.name, value: input.value, caret: input.selectionStart } : null;
};
const restoreLiveSearch = () => {
  if (!liveSearch) return;
  const { name, value, caret } = liveSearch;
  liveSearch = null;
  const input = document.querySelector(`input.table-search[name="${name}"]`);
  if (!input) return;
  input.focus({ preventScroll: true });
  if (input.value !== value) {
    input.value = value;
    input.dispatchEvent(new Event("input", { bubbles: true }));
  }
  input.setSelectionRange(caret, caret);
};
document.addEventListener("turbo:before-render", rememberLiveSearch);
document.addEventListener("turbo:before-frame-render", rememberLiveSearch);
document.addEventListener("turbo:render", restoreLiveSearch);
document.addEventListener("turbo:frame-render", restoreLiveSearch);

// Keeps a checklist-filter dropdown's open/closed state (see shared/_checklist_filter.html.erb) tracked
// in its own hidden field, so the NEXT form submission — whether it's another checkbox in this same
// filter, or something unrelated like the table's search box — carries forward what the user actually did
// (open or closed) instead of the server re-inferring "open" purely from "something is selected", which
// used to reopen a filter the user had deliberately closed as soon as any other control in the same form
// triggered a reload. The native "toggle" event on <details> doesn't bubble, but it does fire during the
// capture phase on ancestors, so one delegated listener here covers every filter on the page without
// needing to re-attach after each Turbo navigation.
document.addEventListener("toggle", (event) => {
  const details = event.target;
  if (!(details instanceof HTMLDetailsElement) || !details.classList.contains("checklist-filter")) return;
  const openField = details.querySelector("[data-checklist-open-field]");
  if (openField) openField.value = details.open ? "1" : "0";
}, true);

// Turbo caches a snapshot of the page you're leaving before every navigation (not just back/forward), and
// shows that snapshot instantly as a preview while it fetches the real page — including whatever a filter
// panel's open/closed state happened to be at that exact moment. Switch tabs right after using a filter
// (open it, check a box — which reloads with the panel still open, matching what you just did) and the
// *next* page you visit briefly flashes that same panel open too, even though it has nothing to do with
// this filter, before the fresh (correctly closed) content replaces it a moment later. Forcing every
// filter closed right before the snapshot is taken means the cached preview never shows one open out of
// context — the live page you're navigating away from is about to be replaced anyway, so this has no
// visible effect there.
document.addEventListener("turbo:before-cache", () => {
  document.querySelectorAll(".checklist-filter[open]").forEach((details) => {
    details.open = false;
    const openField = details.querySelector("[data-checklist-open-field]");
    if (openField) openField.value = "0";
  });
});

// A native <dialog> left open would be snapshotted open in Turbo's page cache and flash back up on the next
// visit — close any before the snapshot is taken.
document.addEventListener("turbo:before-cache", () => {
  document.querySelectorAll("dialog[open]").forEach((dialog) => dialog.close());
});
