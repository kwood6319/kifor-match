import { Controller } from "@hotwired/stimulus";

// One confirm modal shared by several buttons. Each button sets the modal's
// title, form action and method, and optionally a body line, a submit label and
// a submit style (e.g. "primary" for a non-destructive action; danger by default).
export default class extends Controller {
  static targets = ["form", "title", "submit", "method", "body"];
  connect() {
    this.element.addEventListener("show.bs.modal", (event) => {
      const { actionUrl, actionTitle, actionMethod, actionLabel, actionBody, actionVariant } =
        event.relatedTarget?.dataset ?? {};

      this.titleTarget.textContent = actionTitle;
      this.formTarget.action = actionUrl;
      this.methodTarget.value = actionMethod || "delete";
      this.submitTarget.value = actionLabel || this.submitTarget.dataset.defaultLabel;

      if (this.hasBodyTarget) {
        this.bodyTarget.textContent = actionBody || "";
        this.bodyTarget.hidden = !actionBody;
      }

      const variant = actionVariant || "danger";
      this.submitTarget.classList.remove("km--btn-danger", "km--btn-primary");
      this.submitTarget.classList.add(`km--btn-${variant}`);
    });
  }
}
