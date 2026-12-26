const header = document.querySelector('[data-header]')
const navToggle = header.querySelector('.nav-toggle')
const mainNav = header.querySelector('.main-nav')

function setNavigationOpen(open) {
  header.classList.toggle('is-open', open)
  navToggle.setAttribute('aria-expanded', open)
  navToggle.setAttribute('aria-label', open ? '关闭主导航' : '打开主导航')
}

navToggle.hidden = false
header.classList.add('has-navigation')
navToggle.addEventListener('click', () => setNavigationOpen(navToggle.getAttribute('aria-expanded') !== 'true'))
mainNav.addEventListener('click', event => {
  if (event.target.closest('a')) setNavigationOpen(false)
})
header.addEventListener('keydown', event => {
  if (event.key === 'Escape' && navToggle.getAttribute('aria-expanded') === 'true') {
    setNavigationOpen(false)
    navToggle.focus()
  }
})
matchMedia('(max-width: 820px)').addEventListener('change', () => setNavigationOpen(false))

function updateHeaderBorder() {
  header.classList.toggle('is-scrolled', window.scrollY > 4)
}

updateHeaderBorder()
window.addEventListener('scroll', updateHeaderBorder, { passive: true })
