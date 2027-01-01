"use strict";

const root = document.documentElement;
const systemTheme = matchMedia("(prefers-color-scheme: dark)");
function reflectTheme() {
  const dark = root.style.colorScheme ? root.style.colorScheme === "dark" : systemTheme.matches;
  root.classList.toggle("dark", dark);
  document.querySelectorAll("img[data-scheme]").forEach(img => {
    img.src = "images/" + img.dataset.scheme + (dark ? "-dark" : "-light") + ".webp";
  });
}
reflectTheme();
systemTheme.addEventListener("change", reflectTheme);
document.querySelector("#theme").onclick = () => {
  root.style.colorScheme = root.classList.contains("dark") ? "light" : "dark";
  try { localStorage.setItem("oreoshot-theme", root.style.colorScheme); } catch {}
  reflectTheme();
};

const menu = document.querySelector("#menu");
function setMenu(open) {
  menu.setAttribute("aria-expanded", open);
  menu.setAttribute("aria-label", open ? "关闭导航" : "展开导航");
  document.querySelector("#links").classList.toggle("open", open);
}
document.addEventListener("click", e => {
  setMenu(menu.contains(e.target) && menu.getAttribute("aria-expanded") === "false");
});
document.addEventListener("keydown", e => {
  if (e.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
    setMenu(false);
    menu.focus();
  }
});
document.addEventListener("focusin", e => {
  if (!e.target.closest(".nav")) setMenu(false);
});

const movie = document.querySelector("dialog");
document.querySelector("#watch").onclick = e => {
  if (!movie.showModal) return;
  e.preventDefault();
  movie.querySelector("img").src = "images/capture-to-pin.gif";
  movie.showModal();
};
movie.querySelector("button").onclick = () => movie.close();
movie.onclick = e => { if (e.target === movie) movie.close(); };
movie.onclose = () => movie.querySelector("img").removeAttribute("src");

for (const group of document.querySelectorAll(".feature-list, .switcher")) {
  const buttons = group.querySelectorAll("button");
  for (const button of buttons) {
    button.onclick = () => {
      for (const other of buttons) {
        other.setAttribute("aria-pressed", other === button);
        document.getElementById(other.getAttribute("aria-controls")).hidden = other !== button;
      }
    };
  }
}

function showInstall() {
  if (location.hash === "#install") document.getElementById("install").open = true;
}
window.addEventListener("hashchange", showInstall);
showInstall();
