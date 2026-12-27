const wall = document.querySelector('[data-tour]')
const stage = wall.querySelector('.poster-stage')
const tablist = wall.querySelector('.poster-tabs')
const tabs = [...tablist.querySelectorAll('.poster')]
const panels = tabs.map(tab => document.querySelector(tab.hash))
const preview = wall.querySelector('dialog')
const previewImage = preview.querySelector('img')
const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)')
let selected = 0

function showPoster(index, focus = false) {
  selected = (index + tabs.length) % tabs.length
  tabs.forEach((tab, i) => {
    tab.setAttribute('aria-selected', i === selected)
    tab.tabIndex = i === selected ? 0 : -1
    panels[i].hidden = i !== selected
  })
  if (focus) tabs[selected].focus({ preventScroll: true })
}

tablist.setAttribute('role', 'tablist')
tabs.forEach((tab, index) => {
  const panel = panels[index]
  tab.setAttribute('role', 'tab')
  tab.setAttribute('aria-controls', panel.id)
  panel.setAttribute('role', 'tabpanel')
  panel.setAttribute('aria-labelledby', tab.id)
  tab.addEventListener('click', event => {
    event.preventDefault()
    showPoster(index, true)
  })
  tab.addEventListener('keydown', event => {
    const destinations = { ArrowLeft: index - 1, ArrowRight: index + 1, Home: 0, End: tabs.length - 1 }
    if (!(event.key in destinations)) return
    event.preventDefault()
    showPoster(destinations[event.key], true)
  })
  tab.addEventListener('pointermove', event => {
    if (reduceMotion.matches || event.pointerType !== 'mouse') return
    const frame = tab.getBoundingClientRect()
    tab.style.setProperty('--tilt-x', ((0.5 - (event.clientY - frame.top) / frame.height) * 12) + 'deg')
    tab.style.setProperty('--tilt-y', (((event.clientX - frame.left) / frame.width - 0.5) * 16) + 'deg')
  })
  tab.addEventListener('pointerleave', () => {
    tab.style.removeProperty('--tilt-x')
    tab.style.removeProperty('--tilt-y')
  })
})

stage.addEventListener('dragstart', event => event.preventDefault())

let drag
let dragged = false
stage.addEventListener('pointerdown', event => {
  if (!event.isPrimary || event.button !== 0) return
  drag = { id: event.pointerId, x: event.clientX, y: event.clientY }
  dragged = false
})
window.addEventListener('pointerup', event => {
  if (drag?.id !== event.pointerId) return
  const dx = event.clientX - drag.x
  const dy = event.clientY - drag.y
  drag = undefined
  if (Math.abs(dx) < 32 || Math.abs(dx) <= Math.abs(dy)) return
  dragged = true
  showPoster(selected + (dx < 0 ? 1 : -1), tabs.includes(document.activeElement))
})
window.addEventListener('pointercancel', () => { drag = undefined })
stage.addEventListener('click', event => {
  if (!dragged || event.detail === 0) return
  dragged = false
  event.preventDefault()
  event.stopPropagation()
}, { capture: true })

for (const link of wall.querySelectorAll('[data-preview]')) {
  link.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || typeof preview.showModal !== 'function') return
    event.preventDefault()
    previewImage.src = link.href
    previewImage.alt = link.textContent.replace('↗', '').trim()
    preview.showModal()
  })
}

const initial = panels.findIndex(panel => '#' + panel.id === location.hash)
showPoster(Math.max(0, initial))
