
"use strict";

const terrainLink = document.querySelector("[data-terrain-preview]");
const terrainDialog = document.querySelector("#terrain-dialog");

if (terrainLink && terrainDialog && typeof terrainDialog.showModal === "function") {
  terrainLink.addEventListener("click", (event) => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;

    event.preventDefault();
    if (!terrainDialog.querySelector(".terrain-pair")) {
      const pair = terrainLink.closest("figure").querySelector(".terrain-pair").cloneNode(true);
      pair.querySelectorAll("img").forEach((image) => image.removeAttribute("fetchpriority"));
      terrainDialog.querySelector(".terrain-dialog-bar").after(pair);
    }
    terrainDialog.showModal();
  });
}
