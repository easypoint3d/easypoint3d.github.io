"use strict";

const languageLink = document.querySelector("[data-language-link]");
if (languageLink) {
  const target = languageLink.href;

  function keepSection() {
    languageLink.href = target + window.location.hash;
  }

  keepSection();
  window.addEventListener("hashchange", keepSection);
}
