const wall = document.querySelector('[data-tour]')
const scroller = wall.querySelector('.poster-scroll')
const browse = wall.querySelector('.poster-browse')
const tablist = wall.querySelector('.tour-tabs')
const tabs = [...tablist.querySelectorAll('a')]
const panels = tabs.map(tab => document.querySelector(tab.hash))
const preview = wall.querySelector('dialog')
const previewImage = preview.querySelector('img')
const source = preview.querySelector('.cover-source')
const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)')

function showFeature(index, focus = false) {
  const selected = (index + tabs.length) % tabs.length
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
    showFeature(index, true)
  })
  tab.addEventListener('keydown', event => {
    const destinations = { ArrowLeft: index - 1, ArrowRight: index + 1, Home: 0, End: tabs.length - 1 }
    if (!(event.key in destinations)) return
    event.preventDefault()
    showFeature(destinations[event.key], true)
  })
})

function browseCovers(direction) {
  scroller.scrollBy({ left: scroller.clientWidth * 0.72 * direction, behavior: reduceMotion.matches ? 'instant' : 'smooth' })
}

for (const button of browse.querySelectorAll('button')) {
  button.addEventListener('click', () => browseCovers(Number(button.dataset.browse)))
}
scroller.addEventListener('keydown', event => {
  if (event.target !== scroller || !['ArrowLeft', 'ArrowRight'].includes(event.key)) return
  event.preventDefault()
  browseCovers(event.key === 'ArrowLeft' ? -1 : 1)
})
browse.hidden = false

let drag
let suppressClick = false
scroller.addEventListener('pointerdown', event => {
  if (!event.isPrimary || event.pointerType !== 'mouse' || event.button !== 0) return
  drag = { id: event.pointerId, startX: event.clientX, left: scroller.scrollLeft, moved: false }
  suppressClick = false
})
window.addEventListener('pointermove', event => {
  if (drag?.id !== event.pointerId) return
  const distance = event.clientX - drag.startX
  if (!drag.moved && Math.abs(distance) < 12) return
  drag.moved = true
  scroller.classList.add('is-dragging')
  scroller.scrollLeft = drag.left - distance
})
function finishDrag(event) {
  if (drag?.id !== event.pointerId) return
  suppressClick = drag.moved
  drag = undefined
  scroller.classList.remove('is-dragging')
}
window.addEventListener('pointerup', finishDrag)
window.addEventListener('pointercancel', finishDrag)
scroller.addEventListener('click', event => {
  if (!suppressClick || event.detail === 0) return
  suppressClick = false
  event.preventDefault()
  event.stopPropagation()
}, { capture: true })

for (const link of wall.querySelectorAll('[data-preview], [data-cover]')) {
  link.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || typeof preview.showModal !== 'function') return
    event.preventDefault()
    const cover = link.hasAttribute('data-cover') ? link.querySelector('img') : null
    preview.classList.toggle('is-cover', Boolean(cover))
    previewImage.src = cover ? cover.src : link.href
    previewImage.alt = cover ? cover.alt : link.getAttribute('aria-label')
    source.hidden = !cover
    if (cover) source.href = link.href
    preview.showModal()
  })
}

const initial = panels.findIndex(panel => '#' + panel.id === location.hash)
showFeature(Math.max(0, initial))
