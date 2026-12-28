// 发布后，在对应平台填入安装包直链，例如 GitHub Release 附件的下载地址。
const releases = {
  macos: {
    url: "https://github.com/Wusshilan/BOOM/releases/download/v0.2.2-2/BOOM-0.2.2-2-macOS-arm64.dmg",
    label: "v0.2.2 (2) · Apple 芯片 · DMG",
  },
  windows: { url: "", label: "下载安装包" },
  android: { url: "", label: "下载 APK" },
  ipad: { url: "", label: "下载 iPad 版" },
}

for (const card of document.querySelectorAll("[data-platform]")) {
  const release = releases[card.dataset.platform]
  if (!release?.url.startsWith("https://")) continue

  const link = card.querySelector("[data-download]")
  link.href = release.url
  link.hidden = false
  card.classList.add("has-download")
  card.querySelector("[data-status]").textContent = release.label
  card.querySelector("[data-badge]")?.setAttribute("hidden", "")
}
