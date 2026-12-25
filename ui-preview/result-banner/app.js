"use strict";

const displayDuration = 5000;

const device = document.querySelector("#device");
const banner = document.querySelector("#banner-slot");
const message = document.querySelector("#banner-message");
const overwriteLines = [...message.children].map(line => line.textContent);
const announcement = document.querySelector("#announcement");
const previewStatus = document.querySelector("#preview-status");
const pause = document.querySelector("#pause");
const fontSize = document.querySelector("#font-size");
const expire = document.querySelector("#expire");
const screen = document.querySelector("#screen");
const tabs = [...document.querySelectorAll("[data-screen]")];
const clinic = document.querySelector("#clinic-category");
const deleteDialog = document.querySelector("#delete-dialog");

// Start paused so the first comparison has no time limit.
let paused = true;
let remaining = displayDuration;
let deadline = 0;
let timer;

function updateControls() {
  previewStatus.firstElementChild.textContent = banner.hidden ? "お知らせ表示なし" : "お知らせ表示中";
  previewStatus.lastElementChild.textContent = paused ? "タイマー停止中" : "タイマー作動中";
  pause.textContent = paused ? "再生する" : "一時停止";
  pause.setAttribute("aria-disabled", String(banner.hidden));
  expire.setAttribute("aria-disabled", String(banner.hidden));
}

function endNotice() {
  clearTimeout(timer);
  banner.hidden = true;
  paused = true;
  announcement.textContent = "";
  updateControls();
}

function startTimer() {
  deadline = performance.now() + remaining;
  timer = setTimeout(endNotice, remaining);
}

function showNotice(lines) {
  clearTimeout(timer);
  remaining = displayDuration;
  banner.hidden = false;
  banner.classList.remove("arriving");
  // Flush the measured row so the entrance can replay even before the current notice expires.
  void banner.offsetHeight;
  banner.classList.add("arriving");
  message.replaceChildren(...lines.map(text => {
    const line = document.createElement("span");
    line.textContent = text;
    return line;
  }));
  announcement.textContent = lines.join("");
  if (!paused) startTimer();
  updateControls();
}

function showScreen(id) {
  for (const tab of tabs) {
    const active = tab.dataset.screen === id;
    document.getElementById(tab.dataset.screen).hidden = !active;
    if (active) tab.setAttribute("aria-current", "page");
    else tab.removeAttribute("aria-current");
  }
  screen.scrollTop = 0;
}

for (const tab of tabs) {
  tab.addEventListener("click", () => showScreen(tab.dataset.screen));
}

document.querySelector("#replay").addEventListener("click", () => {
  clinic.hidden = false;
  showScreen("home");
  showNotice(overwriteLines);
});

fontSize.addEventListener("click", () => {
  const large = device.classList.toggle("large-text");
  fontSize.setAttribute("aria-pressed", String(large));
});

pause.addEventListener("click", () => {
  if (banner.hidden) return;
  paused = !paused;
  if (paused) {
    remaining = Math.max(0, deadline - performance.now());
    clearTimeout(timer);
  } else {
    startTimer();
  }
  updateControls();
});

expire.addEventListener("click", () => {
  if (!banner.hidden) endNotice();
});

document.querySelector("[data-delete]").addEventListener("click", () => {
  deleteDialog.returnValue = "cancel";
  deleteDialog.showModal();
});

deleteDialog.addEventListener("close", () => {
  if (deleteDialog.returnValue !== "delete") return;
  clinic.hidden = true;
  showScreen("categories");
  showNotice(["カテゴリ「通院・単発」を削除しました"]);
  const heading = document.querySelector("#category-title");
  heading.tabIndex = -1;
  heading.focus({ preventScroll: true });
});

updateControls();
