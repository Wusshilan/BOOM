const tour = document.querySelector('[data-tour]')
const tablist = tour.querySelector('.tour-tabs')
const tabs = [...tablist.querySelectorAll('button')]
const panels = tabs.map(tab => document.getElementById(tab.dataset.panel))

function showTab(index) {
  tabs.forEach((tab, i) => {
    const selected = i === index
    tab.setAttribute('aria-selected', selected)
    tab.tabIndex = selected ? 0 : -1
    panels[i].hidden = !selected
  })
}

tablist.setAttribute('role', 'tablist')
tabs.forEach((tab, index) => {
  const panel = panels[index]
  tab.setAttribute('role', 'tab')
  tab.setAttribute('aria-controls', panel.id)
  panel.setAttribute('role', 'tabpanel')
  panel.setAttribute('aria-labelledby', tab.id)
  panel.tabIndex = 0
  tab.addEventListener('click', () => showTab(index))
  tab.addEventListener('keydown', event => {
    const next = {
      ArrowDown: (index + 1) % tabs.length,
      ArrowRight: (index + 1) % tabs.length,
      ArrowUp: (index + tabs.length - 1) % tabs.length,
      ArrowLeft: (index + tabs.length - 1) % tabs.length,
      Home: 0,
      End: tabs.length - 1,
    }[event.key]
    if (next === undefined) return
    event.preventDefault()
    showTab(next)
    tabs[next].focus()
  })
})
showTab(0)
tablist.hidden = false
