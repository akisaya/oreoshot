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

// Keep a verified ZIP in the HTML when the API is offline or rate limited.
async function latestRelease() {
  const repo = "akisaya/oreoshot";
  const response = await fetch("https://api.github.com/repos/" + repo + "/releases/latest", {
    credentials: "omit", referrerPolicy: "no-referrer"
  });
  if (!response.ok) return;
  const { tag_name: tag, assets } = await response.json();
  if (!/^v\d+\.\d+\.\d+$/.test(tag)) return;
  const file = "OreoShot-" + tag.slice(1) + "-macOS-arm64.zip";
  if (!assets.some(asset => asset.name === file && asset.state === "uploaded")) return;
  const base = "https://github.com/" + repo + "/releases/";
  const label = document.querySelector("[data-version]");
  label.href = base + "tag/" + tag;
  label.textContent = tag;
  for (const link of document.querySelectorAll("[data-download]")) {
    link.href = base + "download/" + tag + "/" + file;
  }
}
latestRelease().catch(() => {});
